# Export the M5 two-card DCP display environment for greetd's Hyprland
# greeter (which runs with source_profile=true and does not use systemd
# user-environment-generators) and login shells, matching the scope of
# the systemd user-environment-generator.
if [ -x /usr/lib/omarchy-aurora/aurora-m5-display-env ]; then
  while IFS= read -r _aurora_m5_kv; do
    case "$_aurora_m5_kv" in
      *=*)
        case "${_aurora_m5_kv%%=*}" in
          ''|[!A-Za-z_]*|*[!A-Za-z0-9_]*) ;;
          *) export "$_aurora_m5_kv" ;;
        esac
        ;;
    esac
  done <<EOF_AURORA_M5_ENV
$(/usr/lib/omarchy-aurora/aurora-m5-display-env)
EOF_AURORA_M5_ENV
  unset _aurora_m5_kv
fi
