set -euo pipefail

# Configuration
BRANCH="${1:-develop}"
OUTPUT_DIR="${2:-/home/ubuntu/docs}"
REPO_URL="https://github.com/PayRam/payram-core.git"
WORK_DIR="/tmp/payram-swagger-$$"
GH_TOKEN=""
# ==============================================================================
# Functions
# ==============================================================================

log() { echo "[$(date +'%H:%M:%S')] $*"; }
error() { log "ERROR: $*" >&2; exit 1; }

# ==============================================================================
# Main Script
# ==============================================================================

log "=== Payram Swagger Generator ==="
log "Branch: $BRANCH"
log "Output: $OUTPUT_DIR"

# Check requirements
command -v git >/dev/null || error "git not installed"
command -v go >/dev/null || error "go not installed"

# Clone repo
log "Cloning repository..."
GIT_URL="$REPO_URL"
[ -n "${GH_TOKEN:-}" ] && GIT_URL=$(echo "$REPO_URL" | sed "s|https://|https://x-access-token:${GH_TOKEN}@|")
rm -rf "$WORK_DIR"
git clone --depth=1 --branch "$BRANCH" "$GIT_URL" "$WORK_DIR" || error "Clone failed"
cd "$WORK_DIR"

# Install dependencies
log "Installing dependencies..."
go mod download || error "Dependency install failed"

# Fix unused imports before running
log "Fixing code issues..."
cd "$WORK_DIR"
# Remove unused fmt imports
sed -i 's/^[[:space:]]*"fmt"$/\/\/ "fmt"/' cmd/swagger_compiler/main.go 2>/dev/null || true
sed -i 's/^[[:space:]]*"fmt"$/\/\/ "fmt"/' cmd/swagger_compiler/utils.go 2>/dev/null || true

# Generate swagger (4 steps)
log "Generating swagger files..."
go run cmd/swagger_compiler/*.go permissions || true
go run cmd/swagger_compiler/*.go routes || true
go run cmd/swagger_compiler/*.go validate || true
go run cmd/openapi_generator/*.go || true

# Validate output
log "Validating output..."
[ -f "docs/swagger.json" ] || error "swagger.json not generated"
[ -s "docs/swagger.json" ] || error "swagger.json is empty"

# Deploy
log "Deploying to $OUTPUT_DIR..."
mkdir -p "$OUTPUT_DIR"
TEMP_DIR="${OUTPUT_DIR}.tmp.$$"
cp -r docs "$TEMP_DIR"
rm -rf "$OUTPUT_DIR"
mv "$TEMP_DIR" "$OUTPUT_DIR"
chmod -R 644 "$OUTPUT_DIR"/*

# Cleanup
log "Cleaning up..."
rm -rf "$WORK_DIR"

log "=== Complete! ==="
log "Docs available at: $OUTPUT_DIR"
log "Mount in Docker: -v $OUTPUT_DIR:/docs"