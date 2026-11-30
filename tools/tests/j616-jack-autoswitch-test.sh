#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/../.." && pwd)
SCRIPT="$ROOT/tools/image/j616-jack-autoswitch.lua"

luac -p "$SCRIPT"

lua - "$SCRIPT" <<'EOF'
local script_path = arg[1]

-- Minimal WirePlumber Lua harness for j616-jack-autoswitch.lua.
local hooks = {}
local metadata_sets = {}
local active_nodes = {}

package.preload["common-utils"] = function()
  return {
    parseParam = function(p, _kind)
      return p
    end,
  }
end

Log = {
  open_topic = function(_topic)
    return { info = function() end, debug = function() end }
  end,
}

Constraint = function(t) return t end
EventInterest = function(t) return t end

Json = {
  Object = function(t)
    return {
      to_string = function()
        return string.format('{"name":"%s"}', t.name)
      end,
    }
  end,
}

SimpleEventHook = function(spec)
  return {
    register = function()
      hooks[spec.name] = spec.execute
    end,
  }
end

local fake_metadata = {
  set = function(_self, subject, key, typ, val)
    table.insert(metadata_sets, { subject = subject, key = key, typ = typ, val = val })
  end,
}

local fake_source = {
  call = function(_self, method, arg1)
    assert(method == "get-object-manager")
    if arg1 == "metadata" then
      return {
        lookup = function() return fake_metadata end,
      }
    elseif arg1 == "node" then
      return {
        iterate = function(_om, constraints)
          local want_dev = nil
          for _, c in ipairs(constraints) do
            if c[1] == "device.id" then want_dev = tonumber(c[3]) end
          end
          local i = 0
          return function()
            while true do
              i = i + 1
              local n = active_nodes[i]
              if not n then return nil end
              if not want_dev or tonumber(n.properties["device.id"]) == want_dev then
                return n
              end
            end
          end
        end,
      }
    end
  end,
}

local function make_device(obj_id, bound_id, autoswitch, routes)
  return {
    id = obj_id,
    ["bound-id"] = bound_id,
    properties = { ["asahi.jack.autoswitch"] = autoswitch },
    iterate_params = function(_self, _kind)
      local i = 0
      return function()
        i = i + 1
        return routes[i]
      end
    end,
  }
end

local function make_event(subject)
  return {
    get_source = function() return fake_source end,
    get_subject = function() return subject end,
  }
end

local function make_si(bound_id, node_name)
  return {
    get_associated_proxy = function(_self, kind)
      assert(kind == "node")
      return {
        properties = {
          ["device.id"] = tostring(bound_id),
          ["node.name"] = node_name,
        },
      }
    end,
  }
end

assert(loadfile(script_path))()

local JACK_SINK = "alsa_output.platform-sound-jack.HiFi__Headphones__sink"
local SPA_ID_INVALID = 0xffffffff

-- 1. Startup with jack unplugged: no switch.
hooks["device/j616-jack-autoswitch-init"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
  { index = 1, name = "[In] Headset", direction = "Input", available = "no" },
})))
assert(#metadata_sets == 0, "startup unplugged must not switch")

-- 2. Startup with another jack already plugged in: no switch.
hooks["device/j616-jack-autoswitch-init"](make_event(make_device(2, 57, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
assert(#metadata_sets == 0, "startup already plugged in must not switch")

-- 3. Input-only route becoming available must not switch sink.
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
  { index = 1, name = "[In] Headset", direction = "Input", available = "yes" },
})))
assert(#metadata_sets == 0, "input route change must not switch sink")

-- 4. Plug-in on device 56 while profile is still "off" (no sink node yet):
--    arms pending switch; an intermediate EnumRoute update (e.g. mic route)
--    keeps it armed until session-item-added promotes the sink.
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
  { index = 1, name = "[In] Headset", direction = "Input", available = "no" },
})))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
  { index = 1, name = "[In] Headset", direction = "Input", available = "yes" },
})))
assert(#metadata_sets == 0, "must wait for sink node when profile was off")

hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(56, JACK_SINK)))
assert(#metadata_sets == 1, "expected 1 default sink promotion")
assert(metadata_sets[1].key == "default.configured.audio.sink")
assert(metadata_sets[1].val == '{"name":"' .. JACK_SINK .. '"}')

-- 5. A second session-item-added or repeated EnumRoute while still plugged in
--    must not re-promote.
hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(56, JACK_SINK)))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
  { index = 1, name = "[In] Headset", direction = "Input", available = "no" },
})))
assert(#metadata_sets == 1, "must not re-promote while jack stays plugged in")

-- 6. Unplug then replug when sink node already exists: promotes immediately.
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
})))
active_nodes = {
  { properties = { ["device.id"] = "56", ["node.name"] = JACK_SINK } },
}
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
assert(#metadata_sets == 2, "expected immediate promotion when sink already exists")
assert(metadata_sets[2].val == '{"name":"' .. JACK_SINK .. '"}')

-- 7. Unplug while pending_switch is armed (before session-item-added arrives)
--    disarms it so a late session-item-added does not promote.
active_nodes = {}
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
})))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
})))
hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(56, JACK_SINK)))
assert(#metadata_sets == 2, "unplug before sink appears must cancel pending switch")

-- 8. External default.configured.audio.sink change while pending_switch is
--    armed disarms the stale pending switch.
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
hooks["device/j616-jack-autoswitch-metadata"](make_event(nil))
hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(56, JACK_SINK)))
assert(#metadata_sets == 2, "manual sink selection must disarm stale pending switch")

-- 9. Device without asahi.jack.autoswitch is ignored.
hooks["device/j616-jack-autoswitch-init"](make_event(make_device(3, 99, nil, {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
})))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(3, 99, nil, {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(99, "other-sink")))
assert(#metadata_sets == 2, "device without asahi.jack.autoswitch must be ignored")

-- 10. Device removal cleans up via local object id even though bound-id is
--     SPA_ID_INVALID on device-removed, so a recycled bound-id (56) neither
--     inherits a leaked pending_switch nor a stale "no" last_avail.
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "no" },
})))
hooks["device/j616-jack-autoswitch-route"](make_event(make_device(1, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
hooks["device/j616-jack-autoswitch-removed"](make_event(make_device(1, SPA_ID_INVALID, "true", {})))
hooks["device/j616-jack-autoswitch-sink"](make_event(make_si(56, "unrelated-recycled-sink")))
assert(#metadata_sets == 2, "removed device must clear pending_switch via device.id")

hooks["device/j616-jack-autoswitch-route"](make_event(make_device(4, 56, "true", {
  { index = 0, name = "[Out] Headphones", direction = "Output", available = "yes" },
})))
assert(#metadata_sets == 2, "re-added already-plugged device on recycled bound-id must not switch")

print("j616-jack-autoswitch-test: all 10 cases passed")
EOF
