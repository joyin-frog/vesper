#!/bin/bash
set -euo pipefail

ffmpeg_bin="${FFMPEG_BIN:-ffmpeg}"
probe_bin="${FFPROBE_BIN:-ffprobe}"
for command in "$ffmpeg_bin" "$probe_bin"; do
    if ! command -v "$command" >/dev/null; then
        printf 'Missing executable: %s\n' "$command" >&2
        exit 2
    fi
done

if [[ "$(uname -s)" != Darwin ]]; then
    printf 'This probe requires macOS and VideoToolbox.\n' >&2
    exit 2
fi

results=$(mktemp -d "${TMPDIR:-/tmp}/private-cinema-decode.XXXXXX")
printf 'Results and samples: %s\n' "$results"
sw_vers
printf 'Architecture: %s\n' "$(uname -m)"
"$ffmpeg_bin" -version | sed -n '1p'

"$ffmpeg_bin" -hide_banner -loglevel error -nostdin \
    -f lavfi -i 'testsrc2=size=1920x1080:rate=24' -t 3 \
    -c:v libx264 -preset ultrafast -g 24 -pix_fmt yuv420p \
    "$results/h264.mp4" 2>"$results/h264-generation.log"
"$ffmpeg_bin" -hide_banner -loglevel error -nostdin \
    -f lavfi -i 'testsrc2=size=3840x2160:rate=24' -t 3 \
    -c:v libx265 -preset ultrafast -pix_fmt yuv420p10le \
    -x265-params 'keyint=24:min-keyint=24:scenecut=0' \
    "$results/hevc-main10.mkv" 2>"$results/hevc-generation.log"

decode() {
    local sample="$1" mode="$2" phase="$3" frame_count="$4" pixel_format="$5"
    local -a input_options=()
    local -a output_options=(-an)

    if [[ "$phase" == seek ]]; then
        input_options+=(-ss 1.5)
    fi
    if [[ "$mode" == videotoolbox ]]; then
        input_options+=(-hwaccel videotoolbox -hwaccel_output_format videotoolbox_vld)
        # hwdownload requires a hardware frame, so software fallback cannot pass.
        output_options+=(-vf "hwdownload,format=$pixel_format")
    else
        input_options+=(-hwaccel none)
    fi

    local label="${sample%.*}-$mode-$phase"
    if "$ffmpeg_bin" -hide_banner -nostdin -loglevel verbose -nostats \
        "${input_options[@]}" -i "$results/$sample" -map 0:v:0 \
        "${output_options[@]}" -frames:v "$frame_count" -progress pipe:1 -f null - \
        >"$results/$label.progress" 2>"$results/$label.log" &&
        awk -F= -v expected="$frame_count" '
            $1 == "frame" { frames = $2 + 0 }
            $1 == "progress" && $2 == "end" { ended = 1 }
            END { exit !(ended && frames == expected) }
        ' "$results/$label.progress"; then
        printf 'PASS %-34s %s frames\n' "$label" "$frame_count"
    else
        printf 'FAIL %s (see %s)\n' "$label" "$results/$label.log" >&2
        return 1
    fi
}

status=0
for sample in h264.mp4 hevc-main10.mkv; do
    "$probe_bin" -v error -select_streams v:0 \
        -show_entries stream=codec_name,profile,width,height,pix_fmt -of compact "$results/$sample"
    pixel_format=nv12
    if [[ "$sample" == hevc-main10.mkv ]]; then
        pixel_format=p010le
    fi
    for mode in software videotoolbox; do
        decode "$sample" "$mode" full 72 "$pixel_format" || status=1
        decode "$sample" "$mode" seek 12 "$pixel_format" || status=1
    done
done
exit "$status"
