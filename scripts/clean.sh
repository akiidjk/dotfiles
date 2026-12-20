#! /bin/bash

set -e  # Exit on error
set -u  # Exit on unset variables
set -o pipefail  # Exit on pipe errors

usage() {
    cat <<'EOF'
Usage: cleansys [--docker | --projects [DAYS] [-n]]
  (no args)          full cleaning: packages, logs, docker, dev caches, old build artifacts
  --docker           only docker/podman (volumes are never touched)
  --projects [DAYS]  only build artifacts (node_modules, target, .zig-cache, .next, .turbo)
                     of projects with no file changed in the last DAYS days (default 14)
  -n                 with --projects: list what would be removed, delete nothing
EOF
}

clean_docker() {
    if command -v docker &>/dev/null; then
        echo -e "\n\033[1;32m🛠️  Cleaning Docker...\033[0m"
        sudo docker system prune -a -f || echo "⚠️ Error cleaning Docker"
    fi
    if command -v podman &>/dev/null; then
        echo -e "\n\033[1;32m🛠️  Cleaning Podman...\033[0m"
        podman system prune -a -f || echo "⚠️ Error cleaning Podman"
    fi
}

# Remove regenerable build artifacts of idle projects. Each directory needs its
# manifest next to it and must not contain git-tracked files. venvs are left
# alone on purpose: they often hold packages no requirements file lists.
clean_projects() {
    local days=$1 dry=$2 dir proj repo recent root roots=()
    local -A idle=()
    for root in ~/WorkSpace ~/.t3/worktrees; do
        if [[ -d $root ]]; then roots+=("$root"); fi
    done
    if [[ ${#roots[@]} -eq 0 ]]; then return 0; fi
    echo -e "\n\033[1;32m🛠️  Build artifacts of projects idle for $days+ days...\033[0m"
    while IFS= read -r -d '' dir; do
        proj=$(dirname "$dir")
        case ${dir##*/} in
            target)      [[ -f $proj/Cargo.toml ]] || continue ;;
            .zig-cache)  [[ -f $proj/build.zig ]] || continue ;;
            *)           [[ -f $proj/package.json ]] || continue ;;
        esac
        # Judge the whole git repo, so an idle package of an active monorepo is
        # kept. Any recent file (build output included) counts as activity; if
        # find fails we can't tell, so treat the repo as active.
        repo=$(git -C "$proj" rev-parse --show-toplevel 2>/dev/null) || repo=$proj
        if [[ -z ${idle[$repo]:-} ]]; then
            if recent=$(find "$repo" \( -name node_modules -o -name .git \) -prune \
                -o -type f -mtime "-$days" -print -quit) && [[ -z $recent ]]; then
                idle[$repo]=yes
            else
                idle[$repo]=no
            fi
        fi
        [[ ${idle[$repo]} == yes ]] || continue
        # CTF repos sometimes commit these directories.
        [[ -z $(git -C "$proj" ls-files -- "$dir" 2>/dev/null) ]] || continue
        du -sh "$dir" || true
        if [[ $dry -eq 0 ]]; then
            rm -rf -- "$dir" || echo "⚠️ Error removing $dir"
        fi
    done < <(find "${roots[@]}" -xdev -name config-backup -prune -o -type d \( -name node_modules -o -name target \
        -o -name .zig-cache -o -name .next -o -name .turbo \) -prune -print0)
}

mode=all days=14 dry=0
while [[ $# -gt 0 ]]; do
    case $1 in
        --docker) mode=docker ;;
        --projects)
            mode=projects
            if [[ ${2:-} =~ ^[0-9]+$ ]]; then days=$((10#$2)); shift; fi ;;
        -n) dry=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
    shift
done
if [[ $dry -eq 1 && $mode != projects ]]; then usage >&2; exit 2; fi
if [[ $days -lt 1 ]]; then echo "DAYS must be at least 1" >&2; exit 2; fi
case $mode in
    docker)   clean_docker; exit 0 ;;
    projects) clean_projects "$days" "$dry"; exit 0 ;;
esac

echo -e "\n\033[1;34m📌 Start the cleaning process...\033[0m\n"

# Cleaning package cache
if command -v yay &>/dev/null; then
    echo -e "\033[1;32m🗑️  Cleaning AUR build cache...\033[0m"
    # -Scc (double c) is required: -Sc alone only removes cache for
    # packages that are no longer installed, so it never touches the
    # build cache of AUR packages you still have installed.
    yay -Scc --noconfirm || echo "⚠️ Error cleaning yay cache"
fi
if command -v paccache &>/dev/null; then
    # Keep last 2 versions of installed packages, drop the rest
    sudo paccache -rk2 || echo "⚠️ Error cleaning pacman cache (installed)"
    # Drop ALL cached versions of packages no longer installed
    sudo paccache -ruk0 || echo "⚠️ Error cleaning pacman cache (uninstalled)"
fi
# `pacman -Scc --noconfirm` was removed: --noconfirm makes pacman accept
# the PROMPT DEFAULT, and the default for "remove ALL files?" is No, so
# that line silently did nothing. paccache above already does the real
# cleaning safely (keeps recent/installed versions instead of nuking all).

# Remove stray sandbox-download leftovers (owned by the `alpm` user) from
# interrupted downloads. pacman's own cache tools can't read these (they're
# directories, not package files) and error out with "Error reading fd 8".
if [[ -d /var/cache/pacman/pkg ]]; then
    sudo find /var/cache/pacman/pkg -maxdepth 1 -type d -name "download-*" -exec rm -rf {} + \
        || echo "⚠️ Error cleaning stray pacman download directories"
fi

# Cleaning system logs
echo -e "\n\033[1;32m🗑️  Cleaning system logs...\033[0m"
sudo journalctl --vacuum-time=7d || echo "⚠️ Error cleaning journal logs"
sudo find /var/log -type f -name "*.log" -mtime +7 -exec rm -f {} \; || echo "⚠️ Error cleaning old logs"

# Cleaning Docker/Podman
clean_docker

# Cleaning development cache
if command -v npm &>/dev/null; then
    echo -e "\n\033[1;32m🛠️  Cleaning npm cache...\033[0m"
    npm cache clean --force || echo "⚠️ Error cleaning npm cache"
    rm -rf ~/.npm/_npx || echo "⚠️ Error cleaning npx cache"  # not covered by `cache clean`
fi
if command -v pip &>/dev/null; then
    echo -e "\n\033[1;32m🛠️  Cleaning pip cache...\033[0m"
    pip cache purge || echo "⚠️ Error cleaning pip cache"
fi
if command -v cargo &>/dev/null; then
    echo -e "\n\033[1;32m🛠️  Cleaning cargo cache...\033[0m"
    rm -rf ~/.cargo/registry ~/.cargo/git || echo "⚠️ Error cleaning cargo cache"
fi

if command -v bun &>/dev/null; then
    echo -e "\n\033[1;32m🛠️  Cleaning bun cache...\033[0m"
    rm -rf ~/.bun/install/cache || echo "⚠️ Error cleaning bun cache"
fi
if command -v go &>/dev/null; then
    echo -e "\n\033[1;32m🛠️  Cleaning go caches...\033[0m"
    # Modules are read-only on disk, so a plain rm -rf would fail.
    go clean -cache -modcache || echo "⚠️ Error cleaning go caches"
fi
# zig, uv, deno and yarn caches live in ~/.cache, wiped below.

clean_projects "$days" 0

# Cleaning thumbnails
echo -e "\n\033[1;32m🖼️  Cleaning old thumbnails...\033[0m"
rm -rf ~/.cache/thumbnails/* || echo "⚠️ Error cleaning thumbnails"

# Cleaning temporary files
echo -e "\n\033[1;32m🗑️  Cleaning temporary files...\033[0m"
sudo rm -rf /tmp/* || echo "⚠️ Error cleaning /tmp"
rm -rf ~/.cache/* || echo "⚠️ Error cleaning user cache"

# Removing orphan packages
orphans=$(pacman -Qdtq || true)  # Se non ci sono orfani, non fallisce
if [[ -n "$orphans" ]]; then
    echo -e "\n\033[1;32m🔍 Removing orphan packages...\033[0m"
    sudo pacman -Rns $orphans --noconfirm || echo "⚠️ Error removing orphan packages"
else
    echo -e "\n\033[1;33m✅ No orphan packages found.\033[0m"
fi

echo -e "\n\033[1;34m✅ Cleaning process completed!\033[0m"
echo -e "\n\033[1;33m🔍 Now check large files manually using ncdu:\033[0m\n"

if command -v ncdu &>/dev/null; then
    ncdu /home
else
    echo "⚠️ ncdu not found. Install it with: sudo pacman -S ncdu"
fi
