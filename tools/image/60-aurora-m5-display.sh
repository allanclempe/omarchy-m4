# Export the M5 two-card DCP display environment for greetd's Hyprland
# greeter (which runs with source_profile=true and does not use systemd
# user-environment-generators) and login shells.
if [ -x /usr/lib/omarchy-aurora/aurora-m5-display-env ]; then
  for _aurora_m5_kv in $(/usr/lib/omarchy-aurora/aurora-m5-display-env); do
    export "$_aurora_m5_kv"
  done
  unset _aurora_m5_kv
fi
