#!/bin/bash

# Configuration
TESTNET_BACKUP_DIR="/home/ubuntu/db_dump/testnet"
MAINNET_BACKUP_DIR="/home/ubuntu/db_dump/mainnet"
KEEP_COUNT=2  # Number of most recent backups to keep
LOG_FILE="/home/ubuntu/automate_update/auto_delete_backups.log"

# Create log directory if it doesn't exist
mkdir -p "$(dirname "$LOG_FILE")"

# Log function
log_message() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

log_message "=========================================="
log_message "Starting backup cleanup script"

# Function to clean up old backups
cleanup_backups() {
  local backup_dir=$1
  local pattern=$2
  local dir_name=$3
  
  # Check if directory exists
  if [ ! -d "$backup_dir" ]; then
    log_message "WARNING: Directory $backup_dir does not exist. Skipping."
    return
  fi
  
  log_message "Processing $dir_name backups in $backup_dir"
  
  # Count total backup files
  local total_files=$(find "$backup_dir" -maxdepth 1 -name "$pattern" -type f | wc -l)
  
  if [ "$total_files" -eq 0 ]; then
    log_message "INFO: No backup files found in $backup_dir"
    return
  fi
  
  log_message "INFO: Found $total_files backup file(s) in $backup_dir"
  
  # If total files <= KEEP_COUNT, don't delete anything
  if [ "$total_files" -le "$KEEP_COUNT" ]; then
    log_message "INFO: Only $total_files file(s) found. Nothing to delete (keeping up to $KEEP_COUNT)."
    return
  fi
  
  # Calculate how many files to delete
  local delete_count=$((total_files - KEEP_COUNT))
  log_message "INFO: Will delete $delete_count older backup(s) and keep the $KEEP_COUNT newest."
  
  # Get list of files to delete (all except the newest KEEP_COUNT)
  # Sort by filename in reverse (newest first), skip first KEEP_COUNT, those are the ones to delete
  local files_to_delete=$(find "$backup_dir" -maxdepth 1 -name "$pattern" -type f | sort -r | tail -n +$((KEEP_COUNT + 1)))
  
  if [ -z "$files_to_delete" ]; then
    log_message "INFO: No files to delete."
    return
  fi
  
  # Log files that will be deleted
  log_message "INFO: Deleting the following $delete_count file(s):"
  echo "$files_to_delete" | while read -r file; do
    log_message "  - $(basename "$file")"
  done
  
  # Delete the files
  local deleted_count=0
  echo "$files_to_delete" | while read -r file; do
    if rm -f "$file"; then
      deleted_count=$((deleted_count + 1))
    else
      log_message "ERROR: Failed to delete $file"
    fi
  done
  
  log_message "SUCCESS: Deleted $delete_count older backup(s) from $dir_name"
}

# Clean up testnet backups
cleanup_backups "$TESTNET_BACKUP_DIR" "payram_testnet_dump_*.backup" "testnet"

# Clean up mainnet backups
cleanup_backups "$MAINNET_BACKUP_DIR" "payram_mainnet_dump_*.backup" "mainnet"

log_message "Backup cleanup completed"
log_message "=========================================="