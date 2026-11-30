-- SPDX-License-Identifier: MIT
--
-- Auto-select the 3.5 mm headphone jack when plugged in on Macs whose
-- speakers and headphone jack are separate PipeWire sinks.
--
-- WirePlumber's default-nodes policy gives default.configured.audio.sink
-- priority 30000+ and every stored sink in default-nodes priority 20000-,
-- skipping priority.session comparison (find-best-default-node.lua) whenever
-- any previously chosen sink is available.  On single-card hardware,
-- find-best-routes.lua switches ports on the same sink when an output route
-- transitions unavailable -> available.  When the jack is its own card and
-- sink (e.g. alsa_card.platform-sound-jack on the J616c), that route switch
-- stays local to the jack card and never changes default.audio.sink.
--
-- For devices marked asahi.jack.autoswitch = true, watch for an Output
-- EnumRoute transitioning from "no" to "yes" at runtime and promote the
-- device's Audio/Sink to default.configured.audio.sink.  Routes already
-- available at startup are recorded without switching, and manual selection
-- while the jack stays plugged in is left untouched.

cutils = require ("common-utils")
log = Log.open_topic ("s-device")

-- Per bound-id state:
--   last_avail[bound_id][route_name] = "yes" | "no" | "unknown"
--   pending_switch[bound_id] = true while waiting for the jack's Audio/Sink
--     node to appear after a profile switch from "off" to "HiFi".
-- Reverse map keyed by local WpObject id (device.id), because on
-- device-removed the proxy is already unbound and device["bound-id"] is
-- SPA_ID_INVALID (0xffffffff).
local last_avail = {}
local pending_switch = {}
local bound_id_by_obj = {}

local function setDefaultSink (source, node_name)
  if not node_name then
    return
  end
  local metadata_om = source:call ("get-object-manager", "metadata")
  local metadata = metadata_om:lookup {
    Constraint { "metadata.name", "=", "default" },
  }
  if not metadata then
    return
  end
  log:info ("promoting newly plugged-in jack sink to default: " .. node_name)
  metadata:set (0, "default.configured.audio.sink", "Spa:String:JSON",
      Json.Object { ["name"] = node_name }:to_string ())
end

local function findDeviceSink (source, bound_id)
  local node_om = source:call ("get-object-manager", "node")
  for node in node_om:iterate {
    Constraint { "media.class", "=", "Audio/Sink", type = "pw-global" },
    Constraint { "device.id", "=", bound_id, type = "pw-global" },
  } do
    return node.properties ["node.name"]
  end
  return nil
end

local function handleDeviceRoutes (source, device, allow_switch)
  if device.properties ["asahi.jack.autoswitch"] ~= "true" then
    return
  end

  local bound_id = tonumber (device ["bound-id"])
  if not bound_id then
    return
  end
  if device.id ~= nil then
    bound_id_by_obj [device.id] = bound_id
  end

  local prev_map = last_avail [bound_id]
  if not prev_map then
    prev_map = {}
    last_avail [bound_id] = prev_map
  end

  local plugged_in = false
  local any_available = false

  for p in device:iterate_params ("EnumRoute") do
    local route = cutils.parseParam (p, "EnumRoute")
    if route and route.direction == "Output" then
      local key = route.name or tostring (route.index)
      local prev = prev_map [key]
      local curr = route.available
      prev_map [key] = curr

      if curr == "yes" then
        any_available = true
        if allow_switch and prev == "no" then
          plugged_in = true
        end
      end
    end
  end

  if not any_available then
    pending_switch [bound_id] = nil
    return
  end

  if plugged_in then
    local sink_name = findDeviceSink (source, bound_id)
    if sink_name then
      pending_switch [bound_id] = nil
      setDefaultSink (source, sink_name)
    else
      pending_switch [bound_id] = true
    end
  end
end

SimpleEventHook {
  name = "device/j616-jack-autoswitch-init",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-added" },
    },
  },
  execute = function (event)
    handleDeviceRoutes (event:get_source (), event:get_subject (), false)
  end
}:register ()

SimpleEventHook {
  name = "device/j616-jack-autoswitch-route",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-params-changed" },
      Constraint { "event.subject.param-id", "=", "EnumRoute" },
    },
  },
  execute = function (event)
    handleDeviceRoutes (event:get_source (), event:get_subject (), true)
  end
}:register ()

SimpleEventHook {
  name = "device/j616-jack-autoswitch-removed",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "device-removed" },
    },
  },
  execute = function (event)
    local device = event:get_subject ()
    local obj_id = device.id
    if obj_id == nil then
      return
    end
    local bound_id = bound_id_by_obj [obj_id]
    bound_id_by_obj [obj_id] = nil
    if bound_id then
      last_avail [bound_id] = nil
      pending_switch [bound_id] = nil
    end
  end
}:register ()

SimpleEventHook {
  name = "device/j616-jack-autoswitch-metadata",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "metadata-changed" },
      Constraint { "metadata.name", "=", "default" },
      Constraint { "event.subject.key", "=", "default.configured.audio.sink" },
    },
  },
  execute = function (_event)
    -- If default.configured.audio.sink is changed while a plug-in switch is
    -- still pending (e.g. user manually picked another sink while the jack card
    -- stayed on the "off" profile), disarm any stale pending switch.
    pending_switch = {}
  end
}:register ()

SimpleEventHook {
  name = "device/j616-jack-autoswitch-sink",
  interests = {
    EventInterest {
      Constraint { "event.type", "=", "session-item-added" },
      Constraint { "event.session-item.interface", "=", "linkable" },
      Constraint { "media.class", "=", "Audio/Sink" },
    },
  },
  execute = function (event)
    local si = event:get_subject ()
    local node = si:get_associated_proxy ("node")
    if not node then
      return
    end
    local bound_id = tonumber (node.properties ["device.id"])
    if not bound_id or not pending_switch [bound_id] then
      return
    end
    pending_switch [bound_id] = nil
    setDefaultSink (event:get_source (), node.properties ["node.name"])
  end
}:register ()
