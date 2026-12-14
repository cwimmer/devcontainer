#!/bin/bash

# Script to update tool versions in Dockerfile, Dockerfile.OpenCode (v1), and
# Dockerfile.OpenCode2 (v2).

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKERFILE_PATH="${SCRIPT_DIR}/../Dockerfile"
OPENCODE_DOCKERFILE_PATH="${SCRIPT_DIR}/../Dockerfile.OpenCode"
OPENCODE2_DOCKERFILE_PATH="${SCRIPT_DIR}/../Dockerfile.OpenCode2"

# Supported tools and their ARG names in Dockerfiles
declare -A TOOL_ARG_NAMES=(
    ["terraform"]="TERRAFORM_VERSION"
    ["golang"]="GOLANG_VERSION"
    ["kubectl"]="KUBECTL_VERSION"
    ["tflint"]="TFLINT_VERSION"
    ["trivy"]="TRIVY_VERSION"
    ["terraform-docs"]="TERRAFORM_DOCS_VERSION"
    ["doctl"]="DOCTL_VERSION"
    ["gh"]="GH_VERSION"
    ["asdf"]="ASDF_VERSION"
    ["bats"]="BATS_VERSION"
    ["helm"]="HELM_VERSION"
    ["kind"]="KIND_VERSION"
    ["kubectx"]="KUBECTX_VERSION"
    ["updatecli"]="UPDATECLI_VERSION"
    ["runner-server"]="RUNNER_SERVER_VERSION"
    ["nodejs"]="NODE_MAJOR"
    ["opencode"]="OPENCODE_VERSION"
    ["opencode2"]="OPENCODE_VERSION"
)

declare -A TOOL_DOCKERFILE_PATHS=(
    ["terraform"]="$DOCKERFILE_PATH"
    ["golang"]="$DOCKERFILE_PATH"
    ["kubectl"]="$DOCKERFILE_PATH"
    ["tflint"]="$DOCKERFILE_PATH"
    ["trivy"]="$DOCKERFILE_PATH"
    ["terraform-docs"]="$DOCKERFILE_PATH"
    ["doctl"]="$DOCKERFILE_PATH"
    ["gh"]="$DOCKERFILE_PATH"
    ["asdf"]="$DOCKERFILE_PATH"
    ["bats"]="$DOCKERFILE_PATH"
    ["helm"]="$DOCKERFILE_PATH"
    ["kind"]="$DOCKERFILE_PATH"
    ["kubectx"]="$DOCKERFILE_PATH"
    ["updatecli"]="$DOCKERFILE_PATH"
    ["runner-server"]="$DOCKERFILE_PATH"
    ["nodejs"]="$OPENCODE_DOCKERFILE_PATH"
    ["opencode"]="$OPENCODE_DOCKERFILE_PATH"
    ["opencode2"]="$OPENCODE2_DOCKERFILE_PATH"
)

# Function to print colored output
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to get the latest Terraform version
get_latest_terraform_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/hashicorp/terraform/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest Terraform version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest Go version
get_latest_golang_version() {
    local latest_version
    latest_version=$(curl -s "https://go.dev/VERSION?m=text" | head -n1 | sed 's|^go||')
    
    if [[ -z "$latest_version" ]]; then
        print_error "Failed to fetch the latest Go version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest kubectl version
get_latest_kubectl_version() {
    local latest_version
    latest_version=$(curl -L -s "https://dl.k8s.io/release/stable.txt" | sed 's|^v||')
    
    if [[ -z "$latest_version" ]]; then
        print_error "Failed to fetch the latest kubectl version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest tflint version
get_latest_tflint_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/terraform-linters/tflint/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest tflint version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest trivy version
get_latest_trivy_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/aquasecurity/trivy/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest trivy version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest terraform-docs version
get_latest_terraform-docs_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/terraform-docs/terraform-docs/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest terraform-docs version"
        return 1
    fi
    
    echo "$latest_version"
}

# Function to get the latest doctl version
get_latest_doctl_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/digitalocean/doctl/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest doctl version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest GitHub CLI version
get_latest_gh_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/cli/cli/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest GitHub CLI version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest Bats version
get_latest_bats_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/bats-core/bats-core/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest Bats version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest helm version
get_latest_helm_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/helm/helm/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest helm version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest Node.js major version
get_latest_nodejs_version() {
    local latest_version
    latest_version=$(curl -s "https://nodejs.org/dist/index.json" | \
                     jq -r '.[0].version' | \
                     sed -E 's|^v([0-9]+)\..*|\1|')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest Node.js version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest stable OpenCode version for a package major
get_latest_opencode_version() {
    local package="$1" major="$2" metadata eligible_versions latest_version
    if ! metadata=$(curl -fsSL -H 'Accept: application/vnd.npm.install-v1+json' \
        "https://registry.npmjs.org/$package"); then
        print_error "Failed to fetch OpenCode $major.x metadata ($package)" >&2
        return 1
    fi
    if ! eligible_versions=$(jq -r --arg major "$major" '
        if type != "object" then error("expected package object")
        elif (.versions | type) != "object" then error("expected versions object")
        else [.versions | keys[] |
            select(test("^" + $major + "\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$"))]
            | .[]
        end' <<< "$metadata"); then
        print_error "Invalid OpenCode metadata ($package): expected a JSON object with a versions object" >&2
        return 1
    fi
    if [[ -z "$eligible_versions" ]]; then
        print_error "No eligible stable OpenCode $major.x release ($package)" >&2
        return 1
    fi

    if ! latest_version=$(printf '%s\n' "$eligible_versions" | LC_ALL=C sort -V | tail -n 1); then
        print_error "Failed to sort eligible stable OpenCode $major.x versions ($package)" >&2
        return 1
    fi
    printf '%s\n' "$latest_version"
}

validate_opencode_version() {
    local tool="$1" version="$2" major pattern
    case "$tool" in
        opencode) major=1 ;;
        opencode2) major=2 ;;
        *) return 0 ;;
    esac
    pattern="^${major}\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$"
    if [[ ! "$version" =~ $pattern ]]; then
        print_error "Invalid $tool version: '$version'; expected stable $major.x.y" >&2
        return 1
    fi
}

# Function to get the latest kind version
get_latest_kind_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/kubernetes-sigs/kind/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest kind version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest kubectx version
get_latest_kubectx_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/ahmetb/kubectx/releases/latest" | \
                     jq -r '.tag_name' | \
                     sed 's|^v||')

    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest kubectx version"
        return 1
    fi

    echo "$latest_version"
}

# Function to get the latest asdf version
get_latest_asdf_version() {
    local latest_version
    latest_version=$(curl -s "https://api.github.com/repos/asdf-vm/asdf/releases/latest" | \
                     jq -r '.tag_name')
    
    if [[ -z "$latest_version" || "$latest_version" == "null" ]]; then
        print_error "Failed to fetch the latest asdf version"
        return 1
    fi
    
    echo "$latest_version"
}

get_latest_stable_github_version() {
    local tool="$1" repository="$2" metadata version
    if ! metadata=$(curl -fsSL "https://api.github.com/repos/$repository/releases/latest"); then
        print_error "Failed to fetch $tool release" >&2
        return 1
    fi
    if ! version=$(jq -esr '
        if length != 1 then error("expected exactly one release") else .[0] end |
        if type == "object" and .draft == false and .prerelease == false
           and (.tag_name | type == "string")
           and (.tag_name | test("^v(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\z"))
        then .tag_name[1:]
        else error("invalid stable release") end' <<< "$metadata"); then
        print_error "Invalid $tool stable release metadata" >&2
        return 1
    fi
    printf '%s\n' "$version"
}

validate_release_tool_version() {
    local tool="$1" version="$2"
    case "$tool" in updatecli|runner-server) ;; *) return 0 ;; esac
    if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
        print_error "Invalid $tool version: '$version'; expected stable MAJOR.MINOR.PATCH" >&2
        return 1
    fi
}

# Function to get the latest version for a tool
get_latest_version() {
    local tool="$1"
    
    case "$tool" in
        terraform)
            get_latest_terraform_version
            ;;
        golang)
            get_latest_golang_version
            ;;
        kubectl)
            get_latest_kubectl_version
            ;;
        tflint)
            get_latest_tflint_version
            ;;
        trivy)
            get_latest_trivy_version
            ;;
        terraform-docs)
            get_latest_terraform-docs_version
            ;;
        doctl)
            get_latest_doctl_version
            ;;
        gh)
            get_latest_gh_version
            ;;
        bats)
            get_latest_bats_version
            ;;
        helm)
            get_latest_helm_version
            ;;
        kind)
            get_latest_kind_version
            ;;
        kubectx)
            get_latest_kubectx_version
            ;;
        updatecli)
            get_latest_stable_github_version "$tool" updatecli/updatecli
            ;;
        runner-server)
            get_latest_stable_github_version "$tool" ChristopherHX/runner.server
            ;;
        nodejs)
            get_latest_nodejs_version
            ;;
        opencode)
            get_latest_opencode_version 'opencode-ai' 1
            ;;
        opencode2)
            get_latest_opencode_version '@opencode/cli' 2
            ;;
        asdf)
            get_latest_asdf_version
            ;;
        *)
            print_error "Unknown tool: $tool"
            return 1
            ;;
    esac
}

# Function to get the Dockerfile path for a tool
get_dockerfile_path() {
    local tool="$1"
    local dockerfile_path

    dockerfile_path="${TOOL_DOCKERFILE_PATHS[$tool]:-}"

    if [[ -z "$dockerfile_path" ]]; then
        print_error "No Dockerfile mapping found for tool: $tool"
        return 1
    fi

    echo "$dockerfile_path"
}

# Function to get current version from Dockerfile
get_current_version() {
    local tool="$1"
    local arg_name="${TOOL_ARG_NAMES[$tool]}"
    local dockerfile_path
    local current_version

    dockerfile_path=$(get_dockerfile_path "$tool") || return 1
    
    current_version=$(grep "^ARG ${arg_name}=" "$dockerfile_path" | cut -d'=' -f2)
    
    if [[ -z "$current_version" ]]; then
        print_error "Could not find ${arg_name} in $(basename "$dockerfile_path")"
        return 1
    fi
    
    echo "$current_version"
}

# Function to update version in Dockerfile
update_version() {
    local tool="$1"
    local new_version="$2"
    local current_version="$3"
    local no_backup="$4"
    local arg_name="${TOOL_ARG_NAMES[$tool]}"
    local dockerfile_path

    dockerfile_path=$(get_dockerfile_path "$tool") || return 1
    
    print_info "Updating $tool version in $(basename "$dockerfile_path") from $current_version to $new_version..."
    
    # Create a backup unless disabled
    if [[ "$no_backup" != "true" ]]; then
        cp "$dockerfile_path" "${dockerfile_path}.backup"
        print_info "Created backup: ${dockerfile_path}.backup"
    fi
    
    # Update the Dockerfile
    sed -i "s|^ARG ${arg_name}=.*|ARG ${arg_name}=$new_version|" "$dockerfile_path"
    
    # Verify the change
    local updated_version
    updated_version=$(get_current_version "$tool")
    
    if [[ "$updated_version" == "$new_version" ]]; then
        print_success "Successfully updated $tool version from $current_version to $new_version"
        if [[ "$no_backup" != "true" ]]; then
            print_info "Backup created at: ${dockerfile_path}.backup"
        fi
    else
        print_error "Failed to update $tool version. Restoring backup..."
        if [[ "$no_backup" != "true" ]]; then
            mv "${dockerfile_path}.backup" "$dockerfile_path"
        fi
        return 1
    fi
}

# Function to process a single tool
process_tool() {
    local tool="$1"
    local check_only="$2"
    local specific_version="$3"
    local no_backup="$4"
    
    print_info "Processing $tool..."
    
    # Get current version
    local current_version
    current_version=$(get_current_version "$tool") || return 1
    print_info "Current $tool version: $current_version"
    
    # Get target version (latest or specific)
    local target_version
    if [[ -n "$specific_version" ]]; then
        target_version="$specific_version"
        print_info "Using specified version: $target_version"
    else
        target_version=$(get_latest_version "$tool") || return 1
        print_info "Latest $tool version: $target_version"
    fi

    validate_opencode_version "$tool" "$target_version" || return 1
    validate_release_tool_version "$tool" "$target_version" || return 1
    
    # Check if update is needed
    if [[ "$current_version" == "$target_version" ]]; then
        print_success "$tool is already using version $target_version"
        return 0
    fi
    
    if [[ "$check_only" == "true" ]]; then
        print_info "Check-only mode: $tool can be updated from $current_version to $target_version"
        return 0
    fi
    
    # Perform update
    if [[ "$no_backup" == "true" ]]; then
        print_warning "Skipping backup creation as requested"
    fi
    
    update_version "$tool" "$target_version" "$current_version" "$no_backup" || return 1
}

# Function to show help
show_help() {
    cat << EOF
Usage: $0 [OPTIONS]

Update tool versions in the Dockerfiles.

OPTIONS:
    -h, --help              Show this help message
    -t, --tool TOOL         Update specific tool
    -a, --all               Update all supported tools in all three Dockerfiles
    -c, --check-only        Only check for updates without making changes
    -v, --version VER       Use specific version instead of latest
    --no-backup            Don't create a backup of the original Dockerfile

EXAMPLES:
    $0 --tool terraform                 # Update Terraform to latest
    $0 --tool golang --version 1.21.5   # Update Go to specific version
    $0 --all                            # Update all tools, including OpenCode v1 and v2
    $0 --all --check-only               # Check all three Dockerfiles without applying
    $0 --tool kubectl --no-backup       # Update without creating backup
    $0 --tool opencode                  # Update OpenCode v1 in Dockerfile.OpenCode
    $0 --tool opencode2                 # Update OpenCode v2 in Dockerfile.OpenCode2

OpenCode discovery selects stable 1.x versions for opencode and stable 2.x
versions for opencode2. Other tools use their existing source behavior.

SUPPORTED TOOLS:
    terraform       - HashiCorp Terraform
    golang          - Go programming language
    kubectl         - Kubernetes CLI
    tflint          - Terraform linter
    trivy           - Container vulnerability scanner
    terraform-docs  - Terraform documentation generator
    doctl           - DigitalOcean CLI
    gh              - GitHub CLI
    bats            - Bash Automated Testing System
    helm            - Kubernetes package manager
    kind            - Kubernetes in Docker
    kubectx         - Kubernetes context and namespace switcher
    updatecli       - Declarative dependency manager
    runner-server   - Local runner backend
    nodejs          - Node.js major version for Dockerfile.OpenCode
    opencode        - OpenCode v1 version for Dockerfile.OpenCode
    opencode2       - OpenCode v2 version for Dockerfile.OpenCode2
    asdf            - Version manager

EOF
}

# Parse command line arguments
CHECK_ONLY=false
SPECIFIC_VERSION=""
NO_BACKUP=false
UPDATE_ALL=false
TOOL=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            show_help
            exit 0
            ;;
        -t|--tool)
            TOOL="$2"
            shift 2
            ;;
        -a|--all)
            UPDATE_ALL=true
            shift
            ;;
        -c|--check-only)
            CHECK_ONLY=true
            shift
            ;;
        -v|--version)
            if [[ $# -lt 2 || -z "${2:-}" ]]; then
                print_error "--version requires a version argument"
                exit 1
            fi
            SPECIFIC_VERSION="$2"
            shift 2
            ;;
        --no-backup)
            NO_BACKUP=true
            shift
            ;;
        *)
            print_error "Unknown option: $1"
            show_help
            exit 1
            ;;
    esac
done

# Main execution
main() {
    print_info "Starting version update script..."
    
    # Validate arguments
    if [[ -z "$TOOL" && "$UPDATE_ALL" != "true" ]]; then
        print_error "Either --tool or --all must be specified"
        show_help
        exit 1
    fi
    
    if [[ -n "$TOOL" && "$UPDATE_ALL" == "true" ]]; then
        print_error "Cannot specify both --tool and --all"
        show_help
        exit 1
    fi
    
    if [[ -n "$SPECIFIC_VERSION" && "$UPDATE_ALL" == "true" ]]; then
        print_error "Cannot specify --version with --all (specific version only works with single tool)"
        show_help
        exit 1
    fi
    
    # Validate tool name
    if [[ -n "$TOOL" && ! -v "TOOL_ARG_NAMES[$TOOL]" ]]; then
        print_error "Unknown tool: $TOOL"
        print_error "Supported tools: ${!TOOL_ARG_NAMES[*]}"
        exit 1
    fi
    
    # Check if required Dockerfiles exist
    if [[ "$UPDATE_ALL" == "true" ]]; then
        if [[ ! -f "$DOCKERFILE_PATH" ]]; then
            print_error "Dockerfile not found at: $DOCKERFILE_PATH"
            exit 1
        fi

        if [[ ! -f "$OPENCODE_DOCKERFILE_PATH" ]]; then
            print_error "Dockerfile.OpenCode not found at: $OPENCODE_DOCKERFILE_PATH"
            exit 1
        fi

        if [[ ! -f "$OPENCODE2_DOCKERFILE_PATH" ]]; then
            print_error "Dockerfile.OpenCode2 not found at: $OPENCODE2_DOCKERFILE_PATH"
            exit 1
        fi

    elif [[ -n "$TOOL" ]]; then
        local dockerfile_path
        dockerfile_path=$(get_dockerfile_path "$TOOL") || exit 1

        if [[ ! -f "$dockerfile_path" ]]; then
            print_error "Required Dockerfile not found at: $dockerfile_path"
            exit 1
        fi
    fi
    
    # Check if required tools are available
    if ! command -v curl &> /dev/null; then
        print_error "curl is required but not installed"
        exit 1
    fi
    
    if ! command -v jq &> /dev/null; then
        print_error "jq is required but not installed"
        exit 1
    fi
    
    # Process tools
    local failed_tools=()
    
    if [[ "$UPDATE_ALL" == "true" ]]; then
        for tool in "${!TOOL_ARG_NAMES[@]}"; do
            echo ""
            if ! process_tool "$tool" "$CHECK_ONLY" "" "$NO_BACKUP"; then
                failed_tools+=("$tool")
            fi
        done
    else
        if ! process_tool "$TOOL" "$CHECK_ONLY" "$SPECIFIC_VERSION" "$NO_BACKUP"; then
            failed_tools+=("$TOOL")
        fi
    fi
    
    # Summary
    echo ""
    if [[ ${#failed_tools[@]} -eq 0 ]]; then
        print_success "All updates completed successfully!"
        if [[ "$CHECK_ONLY" != "true" ]]; then
            print_info "You may want to rebuild your Docker image."
        fi
    else
        print_error "Failed to update the following tools: ${failed_tools[*]}"
        exit 1
    fi
}

# Run main function
main "$@"
