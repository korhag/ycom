#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

scripts_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
project_dir="$(cd -- "$scripts_dir/.." && pwd -P)"
release=4.5.1-stable
version=4.5.1.stable
archive_prefix="Godot_v$release"
release_url="https://github.com/godotengine/godot-builds/releases/download/$release"
checksums="$scripts_dir/godot-4.5.1.sha256"
templates_dir="editor_data/export_templates/$version"
template_files=(version.txt linux_release.x86_64 windows_release_x86_64.exe
    windows_release_x86_64_console.exe macos.zip)
editor_path=godot

case "$(uname -s):$(uname -m)" in
    Linux:x86_64)
        platform=linux-x86_64
        editor_asset=linux.x86_64
        ;;
    Linux:aarch64|Linux:arm64)
        platform=linux-arm64
        editor_asset=linux.arm64
        ;;
    Darwin:x86_64|Darwin:arm64)
        platform=macos-universal
        editor_asset=macos.universal
        editor_path=Godot.app/Contents/MacOS/Godot
        ;;
    *)
        fail 'This installer supports 64-bit Linux and macOS on Intel/AMD and ARM.'
        ;;
esac

toolchain="$project_dir/.toolchain/godot-4.5.1"
destination="$toolchain/$platform"
mkdir -p "$project_dir/builds/linux" "$project_dir/builds/windows" "$toolchain"
touch "$project_dir/.toolchain/.gdignore"

complete() {
    local install_dir="$1" file installed_version
    [[ -x "$install_dir/$editor_path" && -f "$install_dir/_sc_" ]] || return 1
    for file in "${template_files[@]}"; do
        [[ -s "$install_dir/$templates_dir/$file" ]] || return 1
    done
    [[ "$(<"$install_dir/$templates_dir/version.txt")" == "$version" ]] || return 1
    installed_version="$("$install_dir/$editor_path" --version)" || return 1
    [[ "$installed_version" == "$version.official."* ]]
}

if complete "$destination"; then
    printf 'Godot is ready at %s\n' "$destination/$editor_path"
    exit 0
fi

for program in awk unzip; do
    command -v "$program" >/dev/null || fail "Install $program with your OS package manager and rerun this script."
done
if [[ -z "${SWITCHYARD_GODOT_ARCHIVES:-}" ]]; then
    command -v curl >/dev/null || fail 'Install curl with your OS package manager and rerun this script.'
fi
if [[ "$platform" == macos-universal ]]; then
    command -v ditto >/dev/null || fail 'The macOS ditto utility is required.'
    command -v shasum >/dev/null || fail 'The macOS shasum utility is required.'
    hash_command=(shasum -a 256)
else
    command -v sha256sum >/dev/null || fail 'Install GNU coreutils and rerun this script.'
    hash_command=(sha256sum)
fi

lock="$toolchain/.$platform.installing"
mkdir "$lock" 2>/dev/null || fail "Cannot acquire $lock. Check whether another installer is running."
stage=
cleanup() {
    if [[ -n "$stage" ]]; then
        rm -rf -- "$stage"
    fi
    rmdir -- "$lock"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
stage="$(mktemp -d "$toolchain/.install.XXXXXXXX")"
install_dir="$stage/install"
mkdir -p "$install_dir/$templates_dir"
touch "$install_dir/_sc_"

verify_archive() {
    local name="$1" expected actual
    expected="$(awk -v name="$name" '$2 == name { print $1 }' "$checksums")"
    [[ "$expected" =~ ^[[:xdigit:]]{64}$ ]] || fail "Missing SHA-256 for $name."
    if [[ -n "${SWITCHYARD_GODOT_ARCHIVES:-}" ]]; then
        verified_archive="$SWITCHYARD_GODOT_ARCHIVES/$name"
        [[ -f "$verified_archive" ]] || fail "Archive not found at $verified_archive."
    else
        verified_archive="$stage/$name"
        printf 'Downloading %s\n' "$name"
        curl --fail --location --retry 3 --proto '=https' --proto-redir '=https' \
            --output "$verified_archive" "$release_url/$name"
    fi
    actual="$("${hash_command[@]}" < "$verified_archive")"
    [[ "${actual%% *}" == "$expected" ]] || fail "SHA-256 mismatch for $name."
}

verify_archive "${archive_prefix}_$editor_asset.zip"
if [[ "$platform" == macos-universal ]]; then
    ditto -x -k "$verified_archive" "$install_dir"
else
    unzip -p "$verified_archive" "${archive_prefix}_$editor_asset" > "$install_dir/$editor_path"
    chmod u+x "$install_dir/$editor_path"
fi

verify_archive "${archive_prefix}_export_templates.tpz"
entries=()
for file in "${template_files[@]}"; do
    entries+=("templates/$file")
done
unzip -q -j "$verified_archive" "${entries[@]}" -d "$install_dir/$templates_dir"
complete "$install_dir" || fail "The extracted Godot editor or release templates did not pass validation."

# Keep an incomplete prior install until its replacement has been verified.
backup=
if [[ -e "$destination" ]]; then
    backup="$(mktemp -d "$toolchain/.previous.XXXXXXXX")"
    mv -- "$destination" "$backup/"
fi
if ! mv -- "$install_dir" "$destination"; then
    if [[ -n "$backup" ]]; then
        mv -- "$backup/$platform" "$destination" || fail "Previous installation is available at $backup/$platform."
    fi
    fail "Could not publish the installation at $destination."
fi
if [[ -n "$backup" ]]; then
    printf 'Previous installation kept at %s\n' "$backup/$platform"
fi
printf 'Godot is ready at %s\n' "$destination/$editor_path"
