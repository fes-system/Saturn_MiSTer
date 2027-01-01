#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run inside a local verilator_jobs.py lease. Use a private, owned build directory.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 4 || ! -f "$1/OWNER" || ! -f "$2" ]]; then
    echo "Usage: check_boot.sh OWNED_BUILD_DIRECTORY BIOS_FILE [MISTEROSS_ROOT [--continue]]" >&2
    exit 2
fi
build=$(realpath "$1")
bios=$(realpath "$2")
capture=""
run_args=()
if [[ $# == 4 ]]; then
    [[ $4 == --continue ]] || exit 2
    run_args=(--continue)
fi
if [[ $# -ge 3 ]]; then
    capture=$(realpath "$3/boards/de25nano/mister_shell/fes_mister_capture.v")
fi
cd "$(dirname "$0")"
export CCACHE_DISABLE=1
for leaf in smpc memory cd tray irq fm effect sound audio sound_port voice sample_cache audio_queue fx_port fetch dma dsp control draw raster bitmap cells rotation video_cache capture vdp1 vdp2 system; do
    top=fes_saturn_boot_$leaf
    if [[ $leaf == video_cache ]]; then top=fes_saturn_video_cache; fi
    if [[ $leaf == sound_port ]]; then top=fes_saturn_sound_port; fi
    if [[ $leaf == tray ]]; then top=fes_saturn_empty_tray; fi
    if [[ $leaf == capture && -z $capture ]]; then
        echo "SKIP: pass MISTEROSS_ROOT for the DE25 shell capture test"
        continue
    fi
    dir="$build/$leaf"
    if mkdir "$dir"; then
        cp "$build/OWNER" "$dir/OWNER"
    else
        cmp "$build/OWNER" "$dir/OWNER"
    fi
    flags=(--cc --build -j 1 --Mdir "$dir")
    # Accelerate just the SMPC unit's calendar divider. Its command
    # intervals use the independent microsecond enable.
    if [[ $leaf == smpc ]]; then flags+=(-GCLOCK_HZ=1024); fi
    case "$leaf" in
        effect)
            verilator "${flags[@]}" --exe --top "$top" boot_fx_codec.sv boot_fx_store.sv \
                boot_effect.sv "$PWD/test_boot_effect.cpp"
            "$dir/V$top"
            ;;
        fx_port)
            verilator "${flags[@]}" --exe --top "$top" boot_sound_port.sv boot_fx_port.sv \
                "$PWD/test_boot_fx_port.cpp"
            "$dir/V$top"
            ;;
        sound)
            verilator "${flags[@]}" --exe --top "$top" boot_fm.sv boot_fx_codec.sv boot_fx_store.sv \
                boot_effect.sv boot_sound.sv "$PWD/test_boot_sound.cpp"
            "$dir/V$top"
            ;;
        fetch)
            verilator "${flags[@]}" --exe --top "$top" boot_video_port.sv boot_fetch.sv "$PWD/test_boot_fetch.cpp"
            "$dir/V$top"
            ;;
        audio)
            mapfile -t audio < <(awk '$3=="SYSTEMVERILOG_FILE" && $4 ~ /^fes\/m68k\// {print substr($4,5)}' ../files.qip)
            verilator "${flags[@]}" --exe --top "$top" "${audio[@]}" boot_audio.sv "$PWD/test_boot_audio.cpp"
            "$dir/V$top"
            ;;
        control)
            verilator "${flags[@]}" --exe --top "$top" boot_dma.sv boot_dsp.sv boot_control.sv "$PWD/test_boot_control.cpp"
            "$dir/V$top"
            ;;
        bitmap)
            verilator "${flags[@]}" --exe --top "$top" "boot_$leaf.sv" \
                -CFLAGS "-DFES_ADDRESS_TEST -I$build/memory" \
                "$PWD/test_boot_bitmap.cpp" "$build/memory/Vfes_saturn_boot_memory__ALL.a"
            "$dir/V$top"
            ;;
        capture)
            verilator "${flags[@]}" --exe --top test_capture boot_raster.sv boot_backdrop.sv \
                test_capture.sv "$capture" "$PWD/test_capture.cpp"
            "$dir/Vtest_capture"
            ;;
        system)
            top=fes_saturn_console
            # Use the hardware project's own file list for the console.
            mapfile -t rtl < <(awk '$3=="SYSTEMVERILOG_FILE" && sub("^fes/","",$4) {print $4}' ../files.qip)
            capture_flags=(--top "$top")
            if [[ -n $capture ]]; then
                capture_flags=(--top test_boot_capture --prefix "V$top" -CFLAGS -DFES_NATIVE_CAPTURE
                               test_boot_capture.sv "$capture")
            fi
            verilator "${flags[@]}" --exe -Wno-PINMISSING "${capture_flags[@]}" "${rtl[@]}" "$PWD/test_system.cpp"
            "$dir/V$top" "$bios" "${run_args[@]}"
            ;;
        vdp1|vdp2)
            verilator "${flags[@]}" --top "$top" "boot_$leaf.sv"
            if [[ $leaf == vdp2 ]]; then
                root=$(verilator --getenv VERILATOR_ROOT)
                g++ -std=c++20 -pthread -I"$build/vdp1" -I"$build/vdp2" \
                    -I"$root/include" -I"$root/include/vltstd" test_boot_video.cpp \
                    "$build/vdp1/Vfes_saturn_boot_vdp1__ALL.a" "$build/vdp2/Vfes_saturn_boot_vdp2__ALL.a" \
                    "$root/include/verilated.cpp" "$root/include/verilated_threads.cpp" -o "$dir/test"
                "$dir/test"
            fi
            ;;
        *)
            verilator "${flags[@]}" --exe --top "$top" "boot_$leaf.sv" "$PWD/test_boot_$leaf.cpp"
            "$dir/V$top"
            ;;
    esac
done
