#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."

if [[ "$(uname -s)" != Darwin ]]; then
    printf 'macOS is required to package Vesper.\n' >&2
    exit 2
fi

tag="${1:?Usage: package-macos-release.sh <tag> [derived_data_path] [output_dir]}"
derived_data="${2:-${VESPER_DERIVED_DATA_PATH:-$PWD/DerivedData}}"
output_dir="${3:-$derived_data/ReleaseArtifacts}"

marketing_version="$(sed -n 's/^MARKETING_VERSION[[:space:]]*=[[:space:]]*//p' Config/Version.xcconfig | tr -d '[:space:]')"
build_number="$(sed -n 's/^CURRENT_PROJECT_VERSION[[:space:]]*=[[:space:]]*//p' Config/Version.xcconfig | tr -d '[:space:]')"

if [[ -z "$marketing_version" || -z "$build_number" ]]; then
    printf 'Failed to parse Config/Version.xcconfig\n' >&2
    exit 1
fi

tag_base="${tag#v}"
tag_base="${tag_base%%-*}"
if [[ "$tag_base" != "$marketing_version" ]]; then
    printf 'Tag %s does not match MARKETING_VERSION %s in Config/Version.xcconfig\n' "$tag" "$marketing_version" >&2
    exit 1
fi

app_path="$derived_data/Build/Products/Release/Vesper.app"
if [[ ! -d "$app_path" ]]; then
    printf 'Built app not found at %s\n' "$app_path" >&2
    exit 1
fi

plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist")"
plist_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_path/Contents/Info.plist")"
if [[ "$plist_version" != "$marketing_version" || "$plist_build" != "$build_number" ]]; then
    printf 'Info.plist version (%s / %s) disagrees with Version.xcconfig (%s / %s)\n' \
        "$plist_version" "$plist_build" "$marketing_version" "$build_number" >&2
    exit 1
fi

archs="$(lipo -archs "$app_path/Contents/MacOS/Vesper")"
if [[ "$archs" != *arm64* || "$archs" != *x86_64* ]]; then
    printf 'Expected universal binary (arm64 + x86_64), got: %s\n' "$archs" >&2
    exit 1
fi

rm -rf "$output_dir"
mkdir -p "$output_dir"

zip_name="Vesper-${tag}-macos-universal.zip"
dmg_name="Vesper-${tag}-macos-universal.dmg"
zip_path="$output_dir/$zip_name"
dmg_path="$output_dir/$dmg_name"

ditto -c -k --sequesterRsrc --keepParent "$app_path" "$zip_path"

stage_dir="$(mktemp -d "${TMPDIR:-/tmp}/vesper-dmg.XXXXXX")"
trap 'rm -rf "$stage_dir"' EXIT
ditto "$app_path" "$stage_dir/Vesper.app"
ln -s /Applications "$stage_dir/Applications"
cp LICENSE LICENSE_SCOPE.md THIRD_PARTY_NOTICES.md "$stage_dir/"

hdiutil create -volname "Vesper ${tag}" -srcfolder "$stage_dir" -ov -format UDZO "$dmg_path"

(
    cd "$output_dir"
    shasum -a 256 "$dmg_name" "$zip_name" > SHA256SUMS.txt
)

checksums="$(cat "$output_dir/SHA256SUMS.txt")"
changelog_section="$(
    python3 - "$tag" <<'PY'
import pathlib, re, sys
tag = sys.argv[1]
text = pathlib.Path("CHANGELOG.md").read_text(encoding="utf-8")
m = re.search(rf"^##\s+{re.escape(tag)}\b[^\n]*\n(.*?)(?=^##\s+|\Z)", text, re.MULTILINE | re.DOTALL)
print(m.group(1).strip() if m else "")
PY
)"
cat > "$output_dir/RELEASE_NOTES.md" <<EOF
## Vesper ${tag}

${changelog_section}

---

- **应用版本**：\`${marketing_version}\`（Build \`${build_number}\`）
- **安装包架构**：macOS Universal（\`arm64\` Apple Silicon + \`x86_64\` Intel）
- **系统部署目标**：macOS 14.0+（当前 CI 验证环境为 macOS 27 / Xcode 27 / Apple Silicon）
- **播放内核**：内置锁定 \`MPVKit 1.0.0\`（无需额外安装 Homebrew \`mpv\`）

### 安装说明（Ad-hoc 签名预览版）

当前预览构建使用本机 ad-hoc 签名，尚未完成 Apple Developer ID 签名与公证。下载并拖入 \`Applications\` 后，首次打开若遇到 macOS Gatekeeper 提示，可在终端执行：

\`\`\`sh
xattr -dr com.apple.quarantine /Applications/Vesper.app
\`\`\`

或在「系统设置 → 隐私与安全性」中点击「仍要打开」。

### 校验和（SHA-256）

\`\`\`text
${checksums}
\`\`\`

### 许可与边界说明

- 自有代码与文档采用 MIT 许可；第三方依赖（MPVKit / libmpv / FFmpeg 等）及素材许可边界见仓库内的 \`LICENSE_SCOPE.md\` 与 \`THIRD_PARTY_NOTICES.md\`。
- 当前验证范围与尚未实机验收项（macOS 14 / Intel 实机 / HDR 色彩输出等）见 \`docs/03-engineering/VALIDATION.md\`。
EOF

printf 'Packaged release artifacts in %s:\n' "$output_dir"
ls -lh "$output_dir"
