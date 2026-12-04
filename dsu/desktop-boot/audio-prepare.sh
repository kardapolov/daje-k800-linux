#!/bin/sh
set -eu
card=/sys/class/sound/card0
test "$(cat "$card/id")" = audiocodec
install -d -m755 /dev/snd
# /dev is a tmpfs on this image. PulseAudio uses this directory for shared memory.
if [ ! -d /dev/shm ]; then install -d -m1777 /dev/shm; fi
for name in controlC0 pcmC0D0p pcmC0D0c timer; do
    dev=$(cat "/sys/class/sound/$name/dev")
    node=/dev/snd/$name
    test -c "$node" || mknod -m660 "$node" c "${dev%:*}" "${dev#*:}"
    chown root:tablet "$node"
    chmod 660 "$node"
done
# The K800 vendor mixer paths use the headphone DAC for the internal speaker.
amixer -q -c audiocodec cset "name=DAC volume" 160,160
amixer -q -c audiocodec cset "name=Headphone Switch" on
amixer -q -c audiocodec cset "name=HpSpeaker Switch" on
amixer -q -c audiocodec cset "name=ADC Swap" Off
amixer -q -c audiocodec cset "name=ADCR Input MIC2 Boost Switch" off
amixer -q -c audiocodec cset "name=ADCL Input MIC1 Boost Switch" on
