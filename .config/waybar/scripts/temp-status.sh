#!/bin/bash
# Read CPU die temp straight from k10temp (direct PCI read, no EC traffic).
# Uses bash builtins to avoid subshell forks on the 1s poll; falls back to
# matching by hwmon name if the PCI path ever shifts.
raw=
for f in /sys/devices/pci0000:00/0000:00:18.3/hwmon/hwmon*/temp1_input; do
    [ -r "$f" ] && IFS= read -r raw < "$f" && break
done
if [ -z "$raw" ]; then
    for h in /sys/class/hwmon/hwmon*; do
        if [ -r "$h/name" ] && IFS= read -r name < "$h/name" && [ "$name" = "k10temp" ]; then
            [ -r "$h/temp1_input" ] && IFS= read -r raw < "$h/temp1_input"
            break
        fi
    done
fi

if [[ "$raw" =~ ^[0-9]+$ ]]; then
    temp=$(( (raw + 500) / 1000 ))
else
    temp=0
fi

if [ "$temp" -ge 85 ]; then
    class="critical"
elif [ "$temp" -ge 75 ]; then
    class="high"
elif [ "$temp" -ge 60 ]; then
    class="warm"
else
    class="normal"
fi

printf '{"text": "<span color=\\"#888888\\">TEMP</span> %02d°C", "tooltip": "CPU Temp: %02d°C", "class": "%s"}\n' "$temp" "$temp" "$class"
