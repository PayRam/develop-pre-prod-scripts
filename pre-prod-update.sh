#!/bin/bash

# Configuration
IMAGE_NAME="payramapp/payram"
TAG="main"
CONTAINER_NAME="payram-v1"
BACKUP_DIR="$HOME/db_dump/pre_prod"
FORCE_RESTART=$1  # Pass "force" as the argument to force restart
LOCK_FILE="/tmp/payram_preprod_restart.lock"
SLACK_WEBHOOK=""  # Add your Slack webhook URL here for notifications

# PostgreSQL Configuration
POSTGRES_HOST="localhost"
POSTGRES_PORT="5432"
POSTGRES_USER="payram"
POSTGRES_PASSWORD="payram123"
POSTGRES_DATABASE="payram"

# Log file
LOG_FILE="$HOME/deploy/payram_restart.log"
exec > >(tee -a $LOG_FILE) 2>&1

log_message() {
  echo "-------- $1"
}

# Function to send Slack notifications
send_slack_notification() {
  local message="$1"
  local status="${2:-info}"  # Status: info, success, error
  
  # Only send if webhook is configured
  if [ -z "$SLACK_WEBHOOK" ]; then
    return 0
  fi
  
  # Set color based on status
  local color=""
  case "$status" in
    success) color="good" ;;
    error) color="danger" ;;
    *) color="#36a64f" ;;
  esac
  
  # Send to Slack
  curl -s -X POST "$SLACK_WEBHOOK" \
    -H 'Content-Type: application/json' \
    -d "{
      \"attachments\": [{
        \"color\": \"$color\",
        \"text\": \"$message\",
        \"footer\": \"Payram Pre-Prod Update Script\",
        \"ts\": $(date +%s)
      }]
    }" > /dev/null 2>&1
}

log_message "Starting Payram Pre-Prod restart script at $(date)"

# Check if the script is already running (lock file mechanism)
if [ -f "$LOCK_FILE" ]; then
  log_message "Another instance of the script is running. Exiting."
  exit 1
fi

# Create a lock file
touch "$LOCK_FILE"

# Function to clean up the lock file
cleanup() {
  rm -f "$LOCK_FILE"
}
trap cleanup EXIT  # Ensure the lock file is removed when the script exits

# Function to check for a valid digest
validate_digest() {
  local digest=$1
  if [ -z "$digest" ] || [ "$digest" == "null" ]; then
    log_message "Invalid digest: $digest"
    return 1
  else
    return 0
  fi
}

# Function to get remote digest from Docker Hub API
get_remote_digest_api() {
  local image=$1
  local tag=$2
  
  # Extract namespace and repo from image name (format: namespace/repo)
  local namespace=$(echo "$image" | cut -d'/' -f1)
  local repo=$(echo "$image" | cut -d'/' -f2)
  
  log_message "Attempting to fetch remote digest via Docker Hub API..." >&2
  
  # Call Docker Hub API
  local api_response=$(curl -s "https://registry.hub.docker.com/v2/repositories/$namespace/$repo/tags/$tag/" 2>/dev/null)
  
  if [ -z "$api_response" ]; then
    log_message "API call failed: No response received" >&2
    return 1
  fi
  
  # Parse digest from JSON response without jq (extract the top-level tag digest field, not architecture digests)
  # This extracts the digest that appears after "content_type" field, which is the tag-level digest
  local digest=$(echo "$api_response" | grep -oE '"content_type":"[^"]*"[^}]*"digest":"sha256:[^"]*"' | grep -o 'sha256:[^"]*' | head -1)
  
  if [ -z "$digest" ]; then
    log_message "API call failed: Could not parse digest from response" >&2
    return 1
  fi
  
  echo "$digest"
  return 0
}



# Force Restart Logic
if [ "$FORCE_RESTART" == "force" ]; then
  log_message "Force restart detected. Proceeding to restart without digest check."
else
  log_message "Comparing local and remote digests for $IMAGE_NAME:$TAG..."

  # Step 1: Get local digest
  local_digest=$(docker inspect --format='{{index .RepoDigests 0}}' "$IMAGE_NAME:$TAG" 2>/dev/null | cut -d'@' -f2 | tr -d ' ')
  if ! validate_digest "$local_digest"; then
    log_message "Error: Unable to fetch a valid local digest. Exiting."
    exit 1
  fi
  
  log_message "Local digest: $local_digest"

  # Get remote digest via API
  remote_digest=$(get_remote_digest_api "$IMAGE_NAME" "$TAG")
  
  # If API failed, exit and retry on next cron run
  if [ $? -ne 0 ] || ! validate_digest "$remote_digest"; then
    log_message "Failed to fetch remote digest from Docker Hub API. Will retry on next run."
    exit 0
  fi
  
  log_message "Remote digest: $remote_digest"
  
  # Step 4: Compare the local and remote digests
  if [ "$local_digest" == "$remote_digest" ]; then
    log_message "No new image detected for $IMAGE_NAME:$TAG. Exiting."
    exit 0
  else
    log_message "New image detected! Remote digest: $remote_digest, Local digest: $local_digest"
    send_slack_notification "🔔 *Pre-Prod Update Found!*\n\nNew image detected for \`$IMAGE_NAME:$TAG\`\nStarting update process..." "info"
  fi
fi

# Track update status
CONTAINER_STATUS="❌"
BACKUP_SUCCESS=false

# Check if container exists
if docker ps -a --format '{{.Names}}' | grep -q "^$CONTAINER_NAME$"; then
  log_message "Processing $CONTAINER_NAME..."
  
  # Backup PostgreSQL database
  log_message "Taking backup of PostgreSQL database..."
  mkdir -p $BACKUP_DIR
  PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -U $POSTGRES_USER -h $POSTGRES_HOST -p $POSTGRES_PORT -F c -d $POSTGRES_DATABASE -f $BACKUP_DIR/payram_preprod_dump_$(date -u +"%Y-%m-%dT%H:%M:%SZ").backup
  
  if [ $? -eq 0 ]; then
    log_message "PostgreSQL database backup successful."
    BACKUP_SUCCESS=true
    
    # Stop and remove container
    log_message "Stopping $CONTAINER_NAME..."
    docker stop $CONTAINER_NAME
    log_message "Removing $CONTAINER_NAME container..."
    docker rm $CONTAINER_NAME
  else
    log_message "ERROR: PostgreSQL database backup failed! Skipping update."
    send_slack_notification "⚠️ *Pre-Prod Backup Failed*\n\nDatabase backup failed. Stopped updating." "error"
    CONTAINER_STATUS="❌"
  fi
else
  log_message "$CONTAINER_NAME not found, will create new container..."
  BACKUP_SUCCESS=true  # No existing container, safe to proceed
fi

# Remove old image and start new container (if backup succeeded or no container exists)
if [ "$BACKUP_SUCCESS" = true ]; then
  # Generate Swagger Documentation
  log_message "Generating Swagger documentation..."
  sudo bash /home/ubuntu/deploy/generate_swagger_files.sh main
  if [ $? -eq 0 ]; then
    log_message "Swagger documentation generated successfully."
    
    # Copy to preproddocs
    log_message "Creating pre-prod docs..."
    rm -rf /home/ubuntu/preproddocs
    cp -r /home/ubuntu/docs /home/ubuntu/preproddocs
    
    # Update swagger.json host
    log_message "Updating pre-prod swagger host..."
    sed -i 's/"host": "localhost:8080"/"host": "payram-preprod.resuefas.vip:8443"/' /home/ubuntu/preproddocs/swagger.json
    
    # Clean up original docs
    log_message "Cleaning up original docs folder..."
    rm -rf /home/ubuntu/docs
    
    log_message "Documentation setup complete."
  else
    log_message "WARNING: Swagger generation failed, continuing with deployment..."
  fi
  
  log_message "Removing old image..."
  docker rmi $IMAGE_NAME:$TAG 2>/dev/null
  
  log_message "Starting $CONTAINER_NAME (will pull image if needed)..."
  send_slack_notification "🔄 *Starting Pre-Prod Update*\n\nPulling new image and starting container..." "info"
  
  docker run -d \
    --name $CONTAINER_NAME \
    --publish 8080:8080 \
    --publish 8443:8443 \
    --publish 5432:5432 \
    --publish 80:80 \
    --publish 443:443 \
    -e AES_KEY="b9bc5405c90e59b207bdee9319a4e22f46779c2e2ef7776bb5ff2197f55a1f0b" \
    -e SSL_CERT_PATH="/etc/letsencrypt/live/payram-preprod.resuefas.vip" \
    -e BLOCKCHAIN_NETWORK_TYPE="mainnet" \
    -e SERVER="PRODUCTION" \
    -e INFURA_PROJECT_ID="c0638e7428714869b76a5eb75782a312" \
    -e BACKEND_URL="https://payram-preprod.resuefas.vip:8443" \
    -e POSTGRES_DATABASE="$POSTGRES_DATABASE" \
    -e POSTGRES_HOST="$POSTGRES_HOST" \
    -e POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
    -e POSTGRES_USERNAME="$POSTGRES_USER" \
    -v $HOME/.payram-core:/root/payram \
    -v $HOME/.payram-core/db/postgres:/var/lib/payram/db/postgres \
    -v $HOME/.payram-core/log/supervisord:/var/log \
    -v /etc/letsencrypt:/etc/letsencrypt \
    -v /home/ubuntu/preproddocs:/docs \
    $IMAGE_NAME:$TAG
  
  if [ $? -eq 0 ]; then
    log_message "$CONTAINER_NAME is running."
    CONTAINER_STATUS="✅"
    send_slack_notification "🎉 *Pre-Prod Update Completed!*\n\n*Status:* ✅\n\nContainer \`$CONTAINER_NAME\` is running with image \`$IMAGE_NAME:$TAG\`" "success"
  else
    log_message "ERROR: Failed to start $CONTAINER_NAME"
    send_slack_notification "❌ *Pre-Prod Update Failed!*\n\nFailed to start \`$CONTAINER_NAME\` container" "error"
    CONTAINER_STATUS="❌"
  fi
fi

log_message "Container processing completed."

# Send final status for force restart
if [ "$FORCE_RESTART" == "force" ]; then
  send_slack_notification "🔄 *Pre-Prod Force Restart Completed*\n\n*Status:* $CONTAINER_STATUS" "info"
fi

# Perform cleanup
cleanup

# Clean up unused images
docker image prune -f

log_message "Pre-Prod restart script completed at $(date)"
