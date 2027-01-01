-- skymod.rt: the runtime every converted Papyrus script requires. The contract it serves is the
-- `rt` table in mydocs/papyrus-transpiler.md. A Papyrus array is a Lua table of 1 .. #a; the rt.a*
-- functions take and return Papyrus's 0-based positions.
--
-- Receivers are one of three things: a ref (engine userdata wrapping a form), a script instance
-- (a table per form and attached script), or nil, which is Papyrus None.

local world = require("skymod.world")
local is_engine_class, resolve_class_fn = world._is_engine_class, world._resolve_class_fn
local class_chain = __class_chain
local class_of, is_a, warn, script_layers = __class_of, __is_a, __warn, __script_layers
local av_part = __av_part
local resolve_ref, make_zone, spawn_hazard = __resolve, __make_zone, __spawn_hazard
local condition, has_condition = __condition, __has_condition
local add_hook = __add_hook
local run_handler = __run_handler -- (class, name, f, ...): pcall under the budget (handlers.odin)
local lower, format, fmod = string.lower, string.format, math.fmod

local rt = {} -- rt.None is nil

local lowered = {}
local function low(s)
  local l = lowered[s]
  if l == nil then
    l = lower(s)
    lowered[s] = l
  end
  return l
end

local warned = {}
local function warn_once(key, msg)
  if not warned[key] then
    warned[key] = true
    warn(msg)
  end
end

-- ── classes ─────────────────────────────────────────────────────────────────

local classes = {} -- lowercase name -> class table, or false when no file exists
local class_gen = 0 -- a class whose __gen differs has stale flat tables
local ensure_flat

-- changed makes every flat table stale, unless no flat table holds `cls` yet.
local function changed(cls)
  if cls.__gen then class_gen = class_gen + 1 end
end

-- run calls a chunk, warning with its file on error.
local function run(path, f, ...)
  local ok, res = pcall(f, ...)
  if not ok then
    warn(path .. ": " .. tostring(res))
    return nil
  end
  return res
end

-- rt.loader(lname) builds a script's class from every file that ships it, lowest priority first
-- (loader.odin): a full <name>.lua replaces what is below it, a <name>.patch.lua returns a
-- function that edits the class so far.
rt.loader = function(lname)
  local cls
  for _, layer in ipairs(script_layers(lname)) do
    local chunk, err = loadfile(layer.path)
    if not chunk then
      warn(err)
    elseif not layer.patch then
      cls = run(layer.path, chunk) or cls
    elseif not cls then
      warn(layer.path .. ": patches '" .. lname .. "', which nothing below it defines")
    else
      local prev_tick = cls.__fn.ontick
      local edit = run(layer.path, chunk)
      if edit then run(layer.path, edit, cls) end
      if cls.__fn.ontick ~= prev_tick then cls.__custom_tick = true end
    end
  end
  if cls then
    changed(cls)
    ensure_flat(cls)
  end
  return cls
end

-- A function assigned to a class goes into its method table, so hand-written code can say
-- `function C:OnTick()`. Converted code fills `__fn` directly.
local Class = {
  __newindex = function(cls, k, v)
    if type(v) == "function" then
      local lk = low(k)
      cls.__fn[lk] = v
      if lk == "ontick" then cls.__custom_tick = true end
      changed(cls)
    else
      rawset(cls, k, v)
    end
  end,
}

function rt.class(name, parent)
  local cls = setmetatable({
    __name = name,
    __parent = parent and low(parent),
    __fn = {},
    __states = {},
    __vars = {},
    __autoprop = {},
    __params = {},
  }, Class)
  local l = low(name)
  if classes[l] then changed(classes[l]) end
  classes[l] = cls
  return cls
end

function rt.load(name)
  local l = low(name)
  local cls = classes[l]
  if cls == nil then
    cls = rt.loader(l) or false
    classes[l] = cls
  end
  return cls or nil
end

local function parent_of(cls) return cls.__parent and rt.load(cls.__parent) end

local function overlay(to, from)
  if from then
    for k, v in pairs(from) do to[k] = v end
  end
  return to
end

-- accessors maps "__propget_<name>" and "__propset_<name>" to a function or an auto-property's backer.
local function accessors(cls, inherited)
  local out = overlay({}, inherited)
  for k, f in pairs(cls.__fn) do
    if k:find("^__prop[gs]et_") then out[k] = f end
  end
  for name, backer in pairs(cls.__autoprop) do
    out["__propget_" .. name], out["__propset_" .. name] = backer, backer
  end
  return out
end

local ROOT = { __flat = { [""] = {} }, __ancestors = {}, __all_autoprop = {}, __all_params = {}, __accessors = {} }

-- ensure_flat merges what a class inherits into its own tables. In a state, each level's state functions
-- come before its default ones, and both before its parent's.
ensure_flat = function(cls)
  if cls.__gen == class_gen then return end
  local parent = parent_of(cls) or ROOT
  if parent ~= ROOT then ensure_flat(parent) end

  local flat = {}
  local function flatten_state(sk)
    local inherited = parent.__flat[sk] or parent.__flat[""]
    flat[sk] = overlay(overlay(overlay({}, inherited), cls.__fn), cls.__states[sk])
  end
  for sk in pairs(parent.__flat) do flatten_state(sk) end
  for sk in pairs(cls.__states) do
    if not flat[sk] then flatten_state(sk) end
  end

  cls.__flat = flat
  cls.__ancestors = overlay({ [low(cls.__name)] = true }, parent.__ancestors)
  cls.__all_autoprop = overlay(overlay({}, parent.__all_autoprop), cls.__autoprop)
  cls.__all_params = overlay(overlay({}, parent.__all_params), cls.__params)
  cls.__accessors = accessors(cls, parent.__accessors)
  cls.__names = {}
  cls.__plain = {} -- name -> vars key, for a field read and written as stored (Instance's fast path)
  cls.__has_custom_tick = cls.__custom_tick or parent.__has_custom_tick or false
  local def_tick = flat[""]["ontick"]
  local any_tick, state_varies = def_tick ~= nil, false
  for _, fns in pairs(flat) do
    local t = fns["ontick"]
    if t ~= nil then any_tick = true end
    if t ~= def_tick then state_varies = true end
  end
  cls.__ticks = any_tick
  cls.__state_tick = state_varies
  cls.__gen = class_gen
end

local function lookup(cls, state, lname)
  ensure_flat(cls)
  local flat = cls.__flat
  return (state and flat[low(state)] or flat[""])[lname]
end

local function is_subclass(cls, name)
  ensure_flat(cls)
  return cls.__ancestors[low(name)] == true
end

-- defines reports whether `lname` is a function anywhere in the chain, in any state.
local function defines(cls, lname)
  ensure_flat(cls)
  for _, fns in pairs(cls.__flat) do
    if fns[lname] then return true end
  end
  return false
end

-- ── field types ─────────────────────────────────────────────────────────────
-- Hand-written scripts declare `__vars` entries with these (mydocs/script-api.md section 2). Each
-- returns the { type, default } shape the transpiler emits.

local function field(t) return function(v) return { type = t, default = v } end end
rt.bool, rt.int, rt.float, rt.string = field("Bool"), field("Int"), field("Float"), field("String")
rt.timer, rt.stopwatch = field("Timer"), field("Stopwatch")
rt.gametimer, rt.gamestopwatch = field("GameTimer"), field("GameStopwatch")
-- A timer that starts stopped: it reads nil until something sets it.
function rt.timer_off() return { type = "Timer", stopped = true } end
function rt.gametimer_off() return { type = "GameTimer", stopped = true } end
function rt.form(t) return { type = t } end
function rt.array_of(elem) return { type = elem .. "[]" } end

-- A vec3 is a position or an Euler rotation. In `__vars` the value itself declares the field.
local Vec3 = { __name = "vec3" }
function rt.vec3(x, y, z) return setmetatable({ x = x or 0.0, y = y or 0.0, z = z or 0.0 }, Vec3) end
local function is_vec3(v) return getmetatable(v) == Vec3 end
local function copy_vec3(v) return rt.vec3(v.x, v.y, v.z) end

-- A Papyrus array has a fixed length and can hold nil, so its length is kept here, not in the table.
local array_len = setmetatable({}, { __mode = "k" })
local Array = {
  __name = "array",
  __len = function(a) return array_len[a] or 0 end,
}
local function is_array(v) return getmetatable(v) == Array end

local function has_slot(a, k)
  if math.type(k) == "integer" and k >= 1 and k <= #a then return true end
  warn_once("array", "array index out of range")
  return false
end
Array.__newindex = function(a, k, v)
  if has_slot(a, k) then rawset(a, k, v) end
end
Array.__index = function(a, k)
  if math.type(k) == "integer" then has_slot(a, k) end
  return nil
end

-- rt.as_array marks a table (a plugin's array property, whose length is in `_n`) as a Papyrus array.
function rt.as_array(t, n)
  local len = n or t._n or #t
  t._n = nil
  array_len[t] = len
  return setmetatable(t, Array)
end

local function copy_array(a)
  local c = {}
  for i = 1, #a do c[i] = a[i] end
  return rt.as_array(c, #a)
end

-- A sequence is an ordered set of named stages, compared by position (`self.stage < S.Dead`). In
-- `__vars` a stage declares the field; it saves as its name, so adding or reordering stages keeps
-- old saves meaningful.
local Stage = { __name = "stage" }
Stage.__lt = function(a, b) return a.pos < b.pos end
Stage.__le = function(a, b) return a.pos <= b.pos end
Stage.__tostring = function(st) return st.name end
local function is_stage(v) return getmetatable(v) == Stage end

function rt.sequence(...)
  local names = { ... }
  local seq, list = {}, {}
  for i, name in ipairs(names) do
    list[i] = setmetatable({ name = name, pos = i, seq = seq, list = list, first = names[1] }, Stage)
    seq[name] = list[i]
  end
  return seq
end

-- `stage + n` is the stage n places on; past either end it warns and stays.
Stage.__add = function(st, n)
  if type(st) == "number" then st, n = n, st end
  local to = st.list[st.pos + n]
  if to then return to end
  warn("stage " .. st.name .. " + " .. tostring(n) .. " is past the end of its sequence; it stays")
  return st
end

-- spec_of turns a `__vars` entry into its { type, default } shape.
local function spec_of(name, v)
  if is_vec3(v) then return { type = "Vec3", default = v } end
  if is_stage(v) then return { type = "Stage", default = v } end
  if type(v) ~= "table" then error("__vars." .. tostring(name) .. " needs a type: rt.float(" .. tostring(v) .. "), rt.int(...)", 0) end
  return v
end


-- rt.state returns a class's state table, made on first use; `function Busy:OnActivate()` on it
-- lands lowercase, as converted state handlers are.
function rt.state(cls, name)
  local l = low(name)
  local st = cls.__states[l]
  if not st then
    st = {}
    cls.__states[l] = st
  end
  return setmetatable({}, {
    __index = function(_, k) return st[low(k)] end,
    __newindex = function(_, k, v)
      local lk = low(k)
      st[lk] = v
      if lk == "ontick" then cls.__custom_tick = true end
      changed(cls)
    end,
    __pairs = function() return pairs(st) end,
  })
end

-- Clocks: the engine moves them every tick (rt.advance). Sign is the direction, game marks game time.
local clock_kinds = {
  timer = { sign = -1 },
  stopwatch = { sign = 1 },
  gametimer = { sign = -1, game = true },
  gamestopwatch = { sign = 1, game = true },
}

-- A clock field holds the value last written and when (`base`, `since`), on the real clock (seconds)
-- or the game clock (hours). A read is that value moved by the time since, so rt.advance moves two
-- numbers, not every clock, and a read in the tick of its write gives back exactly what was
-- written. Both live beside `vars`, never in it, so only clock keys reach these metamethods; pairs
-- sees them as floats. A nil (or any non-number) is kept and read back as it is: that clock
-- stands still. An instance rt.reset dropped reads the clocks as they were then (`stopped`).
local now_real, now_game = 0.0, 0.0
local epoch, stopped = 0, {} -- stopped[e]: the clocks when rt.reset ended epoch e
local number_type = math.type

-- Unique non-string keys kept directly on each instance (invisible to vars/saves/Instance.__index).
local ONTICK, TICK_LIST, TICK_IDX, TICK_GEN, ACTIVE_TIMERS, DETACHED = {}, {}, {}, {}, {}, {}
local sync_tick

local function watch_vars(inst, vars, fields, watch_state, timer_gated)
  if #fields == 0 and not watch_state then return end
  local kinds, base, since, mine = {}, {}, {}, epoch
  local active_timers = 0
  local cur_state
  if watch_state then
    cur_state = rawget(vars, "::state")
    rawset(vars, "::state", nil)
  end
  local function now_of(kind)
    if mine ~= epoch then
      local c = stopped[mine]
      return kind.game and c.game or c.real
    end
    return kind.game and now_game or now_real
  end
  local function write(kind, k, v, notify)
    local had = number_type(base[k]) ~= nil
    local has = number_type(v) ~= nil
    base[k], since[k] = v, now_of(kind)
    if timer_gated and had ~= has then
      active_timers = active_timers + (has and 1 or -1)
      rawset(inst, ACTIVE_TIMERS, active_timers)
      if notify and (active_timers == 0 or (active_timers == 1 and has)) then
        sync_tick(inst)
      end
    end
  end
  for _, c in ipairs(fields) do
    local kind = clock_kinds[c.kind]
    kinds[c.name] = kind
    write(kind, c.name, rawget(vars, c.name), false)
    rawset(vars, c.name, nil)
  end
  setmetatable(vars, {
    __index = function(_, k)
      if watch_state and k == "::state" then return cur_state end
      local kind, v = kinds[k], base[k]
      if not kind or not number_type(v) then return v end
      return v + kind.sign * (now_of(kind) - since[k])
    end,
    __newindex = function(t, k, v)
      if watch_state and k == "::state" then
        if cur_state ~= v then
          cur_state = v
          sync_tick(inst)
        end
        return
      end
      local kind = kinds[k]
      if not kind then return rawset(t, k, v) end
      write(kind, k, v, true)
    end,
    __pairs = function(t)
      local key, phase = nil, 0 -- 0: plain vars, 1: ::state, 2: clocks
      return function()
        if phase == 0 then
          local k, v = next(t, key)
          if k ~= nil then
            key = k
            return k, v
          end
          phase, key = watch_state and 1 or 2, nil
        end
        if phase == 1 then
          phase = 2
          if cur_state ~= nil then return "::state", cur_state end
        end
        key = next(kinds, key)
        if key ~= nil then return key, t[key] end
      end, t, nil
    end,
  })
end


-- Keys an instance keeps for itself, so no field may use them.
local reserved = { form = true, class = true, vars = true, base = true }

local plain_types = { bool = true, int = true, float = true, string = true, vec3 = true, stage = true }

-- script_typed lists the fields whose type is a script class; reading one gives that script's
-- instance on the form it holds (a plugin or a save stores the bare form).
local function script_typed(specs)
  local out = {}
  for k, s in pairs(specs) do
    local t = low(s.type or "")
    if t ~= "" and not plain_types[t] and not clock_kinds[t] and t:sub(-2) ~= "[]" and not is_engine_class(t) then out[k] = t end
  end
  return out
end

-- ── instances ───────────────────────────────────────────────────────────────

local Instance = {
  __name = "instance",
  __tostring = function(i) return "[" .. i.class.__name .. " " .. tostring(i.form) .. "]" end,
}
local function is_instance(v) return getmetatable(v) == Instance end
local function form_of(v)
  if is_instance(v) then return v.form end
  return v
end
-- PlayerRef stands for the actor the player controls: rt.key(r) is that actor's ref for PlayerRef,
-- else r. Refs are cached one per form, so a table keyed by rt.key(r) has one key per actor.
local PLAYER = ref(0x14)
local function key(r)
  if rawequal(r, PLAYER) then return resolve_ref(r) end
  return r
end
rt.key = key

-- Papyrus `==`: an instance is its form.
Instance.__eq = function(a, b) return rawequal(key(form_of(a)), key(form_of(b))) end

-- Scripts attach under real refs; a lookup by PlayerRef finds the controlled actor's.
local by_ref = { __index = function(t, r) if rawequal(r, PLAYER) then return rawget(t, key(r)) end end }
local instances = setmetatable({}, by_ref) -- ref -> lowercase script name -> instance
local ordered = setmetatable({}, by_ref)   -- ref -> its instances in the order they were made (VMAD order)

-- The tick schedule. An instance whose class defines OnTick joins the group of its TickRate, which
-- never changes, and takes a fixed slot in it: (its place in the group) mod (the group's period in
-- ticks). A tick visits only the slots that are due, so equal rates spread over the period and an
-- idle slot costs nothing. The period needs the tick length, so it is set on the first tick.
local groups = {} -- rate in seconds (0 = every tick) -> { every = ticks or nil, n, slots, waiting }
local rates = {}  -- the group keys, in the order the groups were made
local ticks = 0
local ticking_list, ticking_j, ticking_end

local function place(g, inst)
  local slot = g.n % g.every
  g.n = g.n + 1
  local list = g.slots[slot]
  if not list then
    list = {}
    g.slots[slot] = list
  end
  local idx = #list + 1
  list[idx] = inst
  rawset(inst, TICK_LIST, list)
  rawset(inst, TICK_IDX, idx)
end

local function schedule(inst, rate)
  rate = rate or 0
  local g = groups[rate]
  if not g then
    g = { n = 0, slots = {}, waiting = {} }
    groups[rate] = g
    rates[#rates + 1] = rate
  end
  if g.every then
    place(g, inst)
  else
    local w = g.waiting
    local idx = #w + 1
    w[idx] = inst
    rawset(inst, TICK_LIST, w)
    rawset(inst, TICK_IDX, idx)
  end
end

local function unschedule(inst)
  local list = rawget(inst, TICK_LIST)
  if not list then return end
  local idx = rawget(inst, TICK_IDX)
  local n = #list
  if list == ticking_list and idx <= ticking_end then
    local hole = idx
    if idx <= ticking_j then
      local cur = list[ticking_j]
      list[idx] = cur
      rawset(cur, TICK_IDX, idx)
      hole = ticking_j
      ticking_j = ticking_j - 1
    end
    local tail = list[ticking_end]
    list[hole] = tail
    rawset(tail, TICK_IDX, hole)
    if n > ticking_end then
      local last = list[n]
      list[ticking_end] = last
      rawset(last, TICK_IDX, ticking_end)
    end
    list[n] = nil
    ticking_end = ticking_end - 1
  elseif idx < n then
    local last = list[n]
    list[idx] = last
    rawset(last, TICK_IDX, idx)
    list[n] = nil
  else
    list[n] = nil
  end
  rawset(inst, TICK_LIST, nil)
  rawset(inst, TICK_IDX, nil)
end

-- sync_tick keeps an instance on the tick wheel only while its current state has OnTick
-- (and, for pure transpiled split-wait classes, while at least one split timer is armed).
sync_tick = function(inst)
  if rawget(inst, DETACHED) then return end
  local cls = inst.class
  ensure_flat(cls)
  local st = inst.vars["::state"]
  local fn = (st and cls.__flat[low(st)] or cls.__flat[""])["ontick"]
  rawset(inst, ONTICK, fn)
  rawset(inst, TICK_GEN, class_gen)
  local want = fn ~= nil and (not cls.__timer_tick or (rawget(inst, ACTIVE_TIMERS) or 0) > 0)
  if want then
    if not rawget(inst, TICK_LIST) then schedule(inst, inst.vars.TickRate) end
  else
    unschedule(inst)
  end
end

-- snapshot copies each member's start value; an array is copied so writes into it show as changes.
local function snapshot(vars, specs)
  local base = {}
  for k in pairs(specs) do
    local v = vars[k]
    if is_array(v) then v = copy_array(v) elseif is_vec3(v) then v = copy_vec3(v) end
    base[k] = v
  end
  return base
end

-- A member with no initializer is Null in the file; Papyrus gives it its type's zero.
local zeros = {
  int = 0, float = 0.0, bool = false, string = "",
  timer = 0.0, stopwatch = 0.0, gametimer = 0.0, gamestopwatch = 0.0,
}
local function type_default(t, v, stopped)
  if stopped then return nil end
  if is_vec3(v) then return copy_vec3(v) end
  if v ~= nil then return v end
  return zeros[low(t)]
end

-- merged_specs is every field of a class chain, the nearest class winning. A field that holds nil is in
-- no vars table, so this says what fields an instance has.
local function merged_specs(chain)
  local specs = { ["::state"] = { type = "String" } } -- "" is the empty state, as GetState() reports it before any GotoState
  for i = #chain, 1, -1 do
    for k, v in pairs(chain[i].__vars) do specs[k] = spec_of(k, v) end
  end
  return specs
end

local function clock_fields(specs)
  local list = {}
  for k, s in pairs(specs) do
    if clock_kinds[low(s.type)] then list[#list + 1] = { name = k, kind = low(s.type) } end
  end
  return list
end

-- rt.instance attaches a script to a form: member defaults from every class in the chain, then
-- the plugin's property values (lowercase property name -> value) over their backing members.
function rt.instance(form, script, props)
  local cls = rt.load(script)
  if not cls then
    warn_once("load:" .. low(script), "no script '" .. script .. "'")
    return nil
  end
  local chain = {}
  local c = cls
  while c do
    chain[#chain + 1] = c
    c = parent_of(c)
  end
  ensure_flat(cls)
  local specs = cls.__specs or merged_specs(chain)
  local vars = {}
  for k, s in pairs(specs) do vars[k] = type_default(s.type, s.default, s.stopped) end
  for i = 1, #chain do -- the nearest auto state; OnBeginState does not run for it (CK)
    if chain[i].__autostate then
      vars["::state"] = chain[i].__autostate
      break
    end
  end
  if cls.__specs == nil then
    cls.__specs = specs
    cls.__clocks = clock_fields(specs)
    cls.__script_typed = script_typed(specs)
    local has_split_timer = false
    for k, s in pairs(specs) do
      if reserved[k] then warn(cls.__name .. ": field '" .. k .. "' uses a reserved name") end
      if s.stopped and clock_kinds[low(s.type)] and k:sub(-2) == ".t" then has_split_timer = true end
    end
    cls.__timer_tick = cls.__ticks and not cls.__has_custom_tick and not cls.__state_tick and has_split_timer
  end
  for name, value in pairs(props or {}) do
    if type(value) == "table" and getmetatable(value) == nil then rt.as_array(value) end
    local backer = cls.__all_autoprop[name]
    if backer then vars[backer] = value end
  end
  local inst = setmetatable({ form = form, class = cls, vars = vars, base = snapshot(vars, specs) }, Instance)
  local per = instances[form]
  if not per then
    per = {}
    instances[form] = per
  end
  per[low(script)] = inst
  local list = ordered[form] or {}
  ordered[form] = list
  list[#list + 1] = inst
  watch_vars(inst, vars, cls.__clocks, cls.__state_tick, cls.__timer_tick)
  if cls.__ticks then sync_tick(inst) end
  return inst
end

function rt.instances_of(form) return instances[form] end

-- rt.detach drops a deleted form's instances. They leave the tick schedule, and events queued
-- for the form find no one.
function rt.detach(form)
  local had = instances[form] ~= nil
  for _, inst in ipairs(ordered[form] or {}) do
    rawset(inst, DETACHED, true)
    unschedule(inst)
  end
  instances[form] = nil
  ordered[form] = nil
  return had
end

-- find_instance is the script instance on `ref` whose chain includes class `lname`.
local function find_instance(ref, lname)
  local per = instances[ref]
  if not per then return nil end
  if per[lname] then return per[lname] end
  for _, inst in ipairs(ordered[ref]) do
    if is_subclass(inst.class, lname) then return inst end
  end
  return nil
end

-- ── values ──────────────────────────────────────────────────────────────────

local function to_int(v)
  local ty = type(v)
  if ty == "number" then
    if math.type(v) == "integer" then return v end
    if v ~= v then return 0 end
    return math.tointeger(v >= 0 and math.floor(v) or math.ceil(v)) or 0
  end
  if ty == "boolean" then return v and 1 or 0 end
  if ty == "string" then
    local n = tonumber(v) or tonumber(v:match("^%s*([-+]?%d+)"))
    return n and to_int(n) or 0
  end
  return 0
end

local function to_float(v)
  local ty = type(v)
  if ty == "number" then return v + 0.0 end
  if ty == "boolean" then return v and 1.0 or 0.0 end
  if ty == "string" then
    return (tonumber(v) or tonumber(v:match("^%s*([-+]?%d*%.?%d+)")) or 0) + 0.0
  end
  return 0.0
end

local function to_bool(v)
  if v == nil then return false end
  local ty = type(v)
  if ty == "boolean" then return v end
  if ty == "number" then return v ~= 0 end
  if ty == "string" then return v ~= "" end
  if is_array(v) then return #v > 0 end
  return true
end

local to_string
to_string = function(v)
  if v == nil then return "None" end
  local ty = type(v)
  if ty == "string" then return v end
  if ty == "boolean" then return v and "True" or "False" end
  if ty == "number" then
    if math.type(v) == "integer" then return tostring(v) end
    return format("%f", v)
  end
  if is_array(v) then
    local parts = {}
    for i = 1, #v do parts[i] = to_string(v[i]) end
    return "[" .. table.concat(parts, ", ") .. "]"
  end
  return tostring(v)
end

local function to_object(v, t)
  if v == nil then return nil end
  if is_instance(v) then
    if is_subclass(v.class, t) then return v end
    v = v.form
  end
  if type(v) ~= "userdata" then return nil end
  if is_a(v, t) then return v end
  return find_instance(v, t)
end

local casts = { bool = to_bool, int = to_int, float = to_float, string = to_string }

-- rt.cast converts to a lowercase Papyrus type name. Arrays and "" pass through.
function rt.cast(v, t)
  local f = casts[t]
  if f then return f(v) end
  if t == "" or t:sub(-2) == "[]" then return v end
  return to_object(v, t)
end

function rt.concat(a, b) return to_string(a) .. to_string(b) end

-- Papyrus integer division and modulo truncate toward zero; fmod does, Lua's // does not.
-- rt.cast, concat, idiv and imod must never raise: the transpiler moves them past calls.
function rt.idiv(a, b)
  if b == 0 then
    warn_once("div0", "integer divide by zero")
    return 0
  end
  return (a - fmod(a, b)) // b
end

function rt.imod(a, b)
  if b == 0 then
    warn_once("div0", "integer divide by zero")
    return 0
  end
  return fmod(a, b)
end

-- ── arrays ──────────────────────────────────────────────────────────────────
-- `#a` counts the slots that hold nil too; ipairs stops at the first one.

function rt.array(n, elem)
  local d, a = type_default(elem), {}
  if d ~= nil then
    for i = 1, n do a[i] = d end
  end
  return rt.as_array(a, n)
end

function rt.alen(a)
  if a == nil then return 0 end
  return #a
end

local function in_range(a, i)
  if a == nil or i < 0 or i >= #a then
    warn_once("array", "array index out of range")
    return false
  end
  return true
end

function rt.aget(a, i)
  if not in_range(a, i) then return nil end
  return a[i + 1]
end

function rt.aset(a, i, v)
  if in_range(a, i) then a[i + 1] = v end
end

-- rt.apush and rt.aremove change an array's length, which Papyrus cannot do: for a patch's own queues.
function rt.apush(a, v)
  local n = #a + 1
  array_len[a] = n
  rawset(a, n, v)
end

-- rt.aremove takes out the item at 0-based `i` and returns it.
function rt.aremove(a, i)
  if not in_range(a, i) then return nil end
  local n, v = #a, rawget(a, i + 1)
  for j = i + 1, n - 1 do rawset(a, j, rawget(a, j + 1)) end
  rawset(a, n, nil)
  array_len[a] = n - 1
  return v
end

function rt.afind(a, v, start)
  if a == nil then return -1 end
  start = start or 0
  if start < 0 or start >= #a then return -1 end
  for i = start, #a - 1 do
    if a[i + 1] == v then return i end
  end
  return -1
end

function rt.arfind(a, v, start)
  if a == nil then return -1 end
  start = start or -1
  if start < 0 then start = #a + start end
  if start < 0 or start >= #a then return -1 end
  for i = start, 0, -1 do
    if a[i + 1] == v then return i end
  end
  return -1
end

-- ── arguments ───────────────────────────────────────────────────────────────
-- A parameter list is { {name, default}, ... } in declaration order; an entry with no default is
-- required. A call may leave out trailing arguments, which take their defaults, or pass one plain
-- table of named arguments: `self:Launch{ target = m, speed = 2.0 }`. Only functions declared with
-- rt.params have one: a native's defaults are in its world verb.

local function with_defaults(list, ...)
  local n, first = select('#', ...), ...
  local named = n == 1 and type(first) == "table" and getmetatable(first) == nil
  if not named and n >= #list then return ... end
  local out = {}
  for i = 1, #list do
    local p = list[i]
    local v, passed
    if named then
      v = first[p[1]]
      passed = v ~= nil
    elseif i <= n then
      v, passed = (select(i, ...)), true -- a nil passed on purpose is an argument
    end
    if not passed then
      if #p < 2 then error("missing argument '" .. p[1] .. "'", 3) end
      v = p[2]
    end
    out[i] = v
  end
  if named then
    for k in pairs(first) do
      local known = false
      for i = 1, #list do known = known or list[i][1] == k end
      if not known then error("no parameter '" .. tostring(k) .. "'", 3) end
    end
  end
  return table.unpack(out, 1, #list)
end

-- rt.params declares a script function's parameters, for hand-written scripts:
-- `rt.params(C, "Launch", { {"target"}, {"speed", 1.0} })`.
function rt.params(cls, name, list)
  cls.__params[low(name)] = list
  changed(cls)
end

local function params_of(cls, lname)
  ensure_flat(cls)
  return cls.__all_params[lname]
end

-- Waits return at once: the splitter and the rewrites own every vanilla wait, so a call that gets
-- here is a function neither covers. It is named once, by where it is defined.
local waits = { ["utility.wait"] = true, ["utility.waitgametime"] = true, ["utility.waitmenumode"] = true }
local rt_source = debug.getinfo(1, "S").source

local function warn_wait(fn)
  local level = 2
  local at = debug.getinfo(level, "S")
  while at and at.source == rt_source do
    level = level + 1
    at = debug.getinfo(level, "S")
  end
  local where = at and (at.short_src .. ":" .. at.linedefined) or "?"
  warn_once("wait:" .. where, fn .. " returns at once in the function at " .. where .. ": split or rewrite it")
end

local function unknown_native(class, fn)
  local name = class .. "." .. fn
  warn_once("native:" .. low(name), "unknown native " .. name .. " (not in the declared manifest)")
  return nil
end

function rt.native(class, fn)
  if waits[low(class .. "." .. fn)] then return function() warn_wait(fn) end end
  local _, f = resolve_class_fn(class, fn)
  return f or function() return unknown_native(class, fn) end
end

-- ── calls ───────────────────────────────────────────────────────────────────

local function state_of(recv) return is_instance(recv) and recv.vars["::state"] or nil end

-- resolve finds `lname` for a receiver: an instance's own class chain; for a plain ref the scripts
-- attached to its form first (a property typed as a script holds the bare form), then its engine class.
local function resolve(recv, lname)
  if is_instance(recv) then return lookup(recv.class, state_of(recv), lname), recv end
  local found, owner
  for _, inst in ipairs(ordered[recv] or {}) do
    local f = lookup(inst.class, state_of(inst), lname)
    if f and found and f ~= found then
      error("'" .. lname .. "' is a different function on more than one script on " .. tostring(recv) .. "; rt.cast to one", 3)
    end
    if f and not found then found, owner = f, inst end
  end
  if found then return found, owner end
  local cls = rt.load(class_of(recv))
  local f = cls and lookup(cls, nil, lname)
  if f then return f, recv end
  return nil
end

local condition_methods = {} -- name -> ref:name(...) for a condition function
local function condition_method(name)
  local m = condition_methods[name]
  if not m then
    m = function(self, ...) return condition(self, name, ...) end
    condition_methods[name] = m
  end
  return m
end

-- engine_method is what the engine does for recv:name(): a native on the form's class chain, else the
-- condition function of that name; nil for none.
local function engine_method(recv, name)
  local _, f = resolve_class_fn(class_chain(recv), name)
  if f then return f end
  if has_condition(name) then return condition_method(name) end
end

function rt.call(recv, name, ...)
  if recv == nil then error("'" .. name .. "' called on nil", 2) end
  local lname = low(name)
  local f, self = resolve(recv, lname)
  if f then
    local p = is_instance(self) and params_of(self.class, lname)
    if p then return f(self, with_defaults(p, ...)) end
    return f(self, ...)
  end
  local m = engine_method(recv, name)
  if not m then return unknown_native(class_of(form_of(recv)), name) end
  return m(recv, ...)
end

-- ── names ───────────────────────────────────────────────────────────────────
-- Hand-written code reads and writes an instance's fields as `self.x`, and calls as `self:Name()`. A bare
-- ref has neither: use world.<Class>.<Method>(ref), rt.call(ref, name), rt.get(ref, prop), or rt.cast to
-- its script. Converted code uses `vars` and rt.call directly.

-- name_of says what `k` is on an instance: the vars key of its declared field, true for a function, PROP for a
-- property with get/set functions, or false. In order: a field as written, a script function, a
-- converted member (lowercase) or a property's backer, a full property, then a native. Cached per class.
local PROP = {}
local function name_of(inst, k)
  ensure_flat(inst.class)
  local names = inst.class.__names
  local n = names[k]
  if n ~= nil then return n end
  local specs, l = inst.class.__specs, low(k)
  if specs[k] then
    n = k
  elseif defines(inst.class, l) then
    if specs[l] then
      error("'" .. tostring(k) .. "' is both a member and a function of " .. inst.class.__name .. "; use self.vars." .. l .. " or rt.call", 3)
    end
    n = true
  elseif specs[l] then
    n = l
  else
    n = inst.class.__all_autoprop[l]
    if not n and defines(inst.class, "__propget_" .. l) then n = PROP end
    n = n or engine_method(inst, k) ~= nil
  end
  names[k] = n
  return n
end

local methods = {} -- name -> caller, shared by every receiver
local function caller(k)
  local m = methods[k]
  if not m then
    m = function(self, ...) return rt.call(self, k, ...) end
    methods[k] = m
  end
  return m
end

local function no_name(recv, k) error("no field or function '" .. tostring(k) .. "' on " .. tostring(recv), 3) end

Instance.__index = function(inst, k)
  local cls = inst.class
  local n = cls.__gen == class_gen and cls.__plain[k]
  if n then return inst.vars[n] end
  n = name_of(inst, k)
  if type(n) == "string" then
    local v, t = inst.vars[n], cls.__script_typed[n]
    if not t and n ~= "TickRate" then cls.__plain[k] = n end
    if t and type(v) == "userdata" then return find_instance(v, t) or v end
    return v
  end
  if n == PROP then return rt.get(inst, k) end
  if n then return caller(k) end
  no_name(inst, k)
end

-- A write must name a declared field, so a typo cannot make a member that is never saved.
Instance.__newindex = function(inst, k, v)
  local cls = inst.class
  local n = cls.__gen == class_gen and cls.__plain[k]
  if not n then
    n = name_of(inst, k)
    if n == PROP then return rt.set(inst, k, v) end
    if type(n) ~= "string" then no_name(inst, k) end
    if n == "TickRate" then error("TickRate is fixed when the instance is made", 2) end
  end
  inst.vars[n] = v
end

function rt.static(class, name, ...)
  local cls = rt.load(class)
  local f = cls and lookup(cls, nil, low(name))
  if f then
    local p = params_of(cls, low(name))
    if p then return f(with_defaults(p, ...)) end
    return f(...)
  end
  return rt.native(class, name)(...)
end

function rt.parent(self, class, name, ...)
  local cls = rt.load(class)
  local up = cls and parent_of(cls)
  local f = up and lookup(up, state_of(self), low(name))
  if f then
    local p = params_of(up, low(name))
    if p then return f(self, with_defaults(p, ...)) end
    return f(self, ...)
  end
  -- a patch that takes a parent's waits takes its OnTick too; a subclass's chained call finds none
  if low(name) ~= "ontick" then warn_once("parent:" .. low(class) .. "." .. low(name), "no parent '" .. name .. "' above " .. class) end
  return nil
end

-- rt.goto_state is Papyrus GotoState: OnEndState runs in the old state, then OnBeginState in the new one.
function rt.goto_state(self, state)
  local leave = lookup(self.class, state_of(self), "onendstate")
  if leave then leave(self) end
  self.vars["::state"] = state or ""
  local enter = lookup(self.class, state_of(self), "onbeginstate")
  if enter then enter(self) end
end

-- rt.event runs a handler if the instance has one, isolated: an error or a runaway loop ends this
-- handler only, with a warning. Missing handlers are the norm, so they are silent.
function rt.event(inst, name, ...)
  local f = lookup(inst.class, state_of(inst), low(name))
  if not f then return end
  local ok, err = run_handler(inst.class.__name, name, f, inst, ...)
  if not ok then warn(tostring(inst) .. " " .. name .. ": " .. tostring(err)) end
end

-- rt.fragment runs fragment `fn` of the script `file` on `form`: a quest stage's, a topic info's.
function rt.fragment(form, file, fn, ...)
  local inst = find_instance(form, low(file))
  if not inst then
    warn_once("frag:" .. low(file), "no fragment script '" .. file .. "' on " .. tostring(form))
    return
  end
  rt.event(inst, fn, ...)
end

-- rt.guard runs any function the way a handler runs: under the budget, an error only warns.
function rt.guard(label, f, ...)
  local ok, err = run_handler(label, "guard", f, ...)
  if not ok then warn(label .. ": " .. tostring(err)) end
  return ok
end

-- rt.procedure runs one tick of a package procedure a mod wrote: `Procedure(actor, dt, ...inputs)` on
-- the class named like the PNAM. It returns "running", "done" or "failed", then where to walk (a
-- ref or a vec3, or nothing to stand) and a gait ("walk", "jog", "run", "fastwalk").
function rt.procedure(name, actor, dt, ...)
  local cls = rt.load(name)
  local f = cls and lookup(cls, nil, "procedure")
  if not f then
    warn_once("proc:" .. low(name), "no package procedure '" .. name .. "'")
    return "failed"
  end
  local ok, status, goal, gait = run_handler(name, "Procedure", f, actor, dt, ...)
  if not ok then
    warn("procedure " .. name .. ": " .. tostring(status))
    return "failed"
  end
  return status, goal, gait
end

-- rt.send queues an event for every script on `form`, and reports whether `form` has any; rt.drain
-- runs the queue, once per tick. An event sent while the queue drains runs on the next drain, as
-- Papyrus queues it too.
local queue = {}

function rt.send(form, name, ...)
  if not instances[form] then return false end
  queue[#queue + 1] = { form = form, name = name, args = table.pack(...) }
  return true
end

-- rt.anim_event(sender, name) sends an animation event through the registrations (drivers use it
-- in place of the animation system).
rt.anim_event = __anim_event

-- rt.ticking: an instance on `form` has OnTick in its current state.
function rt.ticking(form)
  for _, inst in ipairs(ordered[form] or {}) do
    if lookup(inst.class, state_of(inst), "ontick") then return true end
  end
  return false
end

-- check_anim_handler: a script on `form` with an OnAnimationEvent handler never hears `event`,
-- because its form did not register for it. Say so once (script-api.md section 4).
function rt.check_anim_handler(form, event)
  for _, inst in ipairs(ordered[form] or {}) do
    if lookup(inst.class, state_of(inst), "onanimationevent") then
      local name = inst.class.__name
      warn_once("anim:" .. low(name) .. ":" .. low(event),
        name .. " handles OnAnimationEvent but did not register for '" .. event .. "' on its own ref")
    end
  end
end

function rt.drain()
  local q = queue
  queue = {}
  for _, e in ipairs(q) do
    for _, inst in ipairs(ordered[e.form] or {}) do
      rt.event(inst, e.name, table.unpack(e.args, 1, e.args.n))
    end
  end
  return #q
end

-- rt.advance moves the real clock by `dt` seconds and the game clock by `game_dt` hours, and with
-- them every clock field. Once per tick, before any handler of that tick runs.
function rt.advance(dt, game_dt)
  now_real = now_real + dt
  now_game = now_game + game_dt
end

-- rt.tick calls OnTick on the active instances due this tick, once per tick after the queue drains.
function rt.tick(dt)
  for i = 1, #rates do
    local g = groups[rates[i]]
    if not g.every then
      g.every = math.max(1, math.floor(rates[i] / dt + 0.5))
      local w = g.waiting
      g.waiting = nil
      for j = 1, #w do
        local inst = w[j]
        rawset(inst, TICK_LIST, nil)
        rawset(inst, TICK_IDX, nil)
        place(g, inst)
      end
    end
    local list = g.slots[ticks % g.every]
    if list and #list > 0 then
      ticking_list, ticking_j, ticking_end = list, 1, #list
      while ticking_j <= ticking_end do
        local inst = list[ticking_j]
        local cls = inst.class
        if rawget(inst, TICK_GEN) ~= class_gen then sync_tick(inst) end
        local f = rawget(inst, ONTICK)
        if f then
          local ok, err = run_handler(cls.__name, "OnTick", f, inst)
          if not ok then warn(tostring(inst) .. " OnTick: " .. tostring(err)) end
        end
        ticking_j = ticking_j + 1
      end
      ticking_list = nil
    end
  end
  ticks = ticks + 1
end

local starting        -- during game start: { forms = attached, fresh = those that run OnInit }
local game_loading = false
local resist -- the core Resist hook (above rt.hook)

local function send_now(form, name)
  for _, inst in ipairs(ordered[form] or {}) do rt.event(inst, name) end
end

-- rt.attach gives a form its scripts: every instance first, so siblings can find each other, then
-- OnInit on each when `init` is set (at game start, OnInit waits for rt.start_end). `list` is
-- { {name = ..., props = {...}}, ... }. A form that already has instances keeps them, so a cell that
-- loads again does not re-run OnInit.
function rt.attach(form, list, init)
  if instances[form] then return 0 end
  local made = 0
  for _, s in ipairs(list) do
    if rt.instance(form, s.name, s.props) then made = made + 1 end
  end
  if made > 0 and starting then
    starting.forms[#starting.forms + 1] = form
    if init then starting.fresh[#starting.fresh + 1] = form end
  elseif made > 0 and init then
    send_now(form, "OnInit")
  end
  return made
end

-- rt.start_begin and rt.start_end bracket game start (new game or load). Between them rt.attach
-- defers OnInit; rt.start_end sends OnGameLoaded to every form attached, then OnInit to the new ones.
-- rt.actor_value works only inside OnGameLoaded.
function rt.start_begin()
  add_hook("Resist", { magichit = resist }, true)
  starting = { forms = {}, fresh = {} }
end

function rt.start_end()
  local s = starting
  starting = nil
  game_loading = true
  for i = 1, #s.forms do send_now(s.forms[i], "OnGameLoaded") end
  game_loading = false
  for i = 1, #s.fresh do send_now(s.fresh[i], "OnInit") end
end

-- rt.actor_value(name, {default = v, kind = "static" | "latched" | "pool" | "timer" | "stopwatch" |
-- "gametimer" | "gamestopwatch"}) creates a mod actor value, or gets it when it exists. The kind
-- defaults to static; a clock kind moves by itself, like the script clock fields.
function rt.actor_value(name, opts)
  if not game_loading then error("rt.actor_value outside OnGameLoaded", 2) end
  opts = opts or {}
  __actor_value(name, opts.default or 0.0, opts.kind or "static")
end

-- rt.ref(name) is the form "File.esm:012FCD", an inklib id or an editor id names, for a property that holds a form.
rt.ref = __ref

-- rt.global.<Name> is a GLOB's value by editor id: the naming rule's global.<Name>.
rt.global = __globals

-- rt.hook(name, { <kind> = function(ctx) end, ... }) adds a hook, or replaces the one called
-- `name` (in any case) in its place; rt.hook(name, nil) removes it. With tags = { "magic.fire", ... }
-- it runs only where each tag is on the source, or on the target of a hit; for magichit on the effect or
-- the target, since a spell has the tags of all its effects. Each kind runs at one engine moment:
--   magiccost   a spell is cast (part cost, in Magicka)
--   magichit    an effect lands, from any source, before the effect's own behavior (effect; parts m, d)
--   meleecost   a melee swing starts (power, bash; part cost, in Stamina)
--   archcost    a bow or crossbow shot starts (part cost, in Stamina)
--   meleehit    a melee hit lands, before the combat seam's damage (power, sneak, bash; parts
--               damage, armor_pen (the target's armor rating), crit_chance (percent), crit_damage,
--               power_mult, sneak_mult)
--               h.apply(spell) puts a spell (by name, or a form) on the target once the hit lands
--   archhit     a shot lands: as meleehit
--   armorhit    a hit meets one worn piece (part rating)
--   action      generic: as any of magiccost, meleecost and archcost, after that kind's function
--   hit         generic: as any of magichit, meleehit, archhit and armorhit, likewise
-- Every context has kind (the moment's, for a generic hook), actor (who casts, attacks or wears), target (who it lands on; none for the
-- costs and armorhit) and source (the spell, weapon or piece), and global. A part is
-- { add = 0, mult = 1 }; a hook changes add and mult, or gives set, and the engine makes set, else
-- (value + add) * mult, so hooks' order does not change it. value is the number before the hooks
-- where the engine has it (magichit's m and d, the costs); the hits' parts are composed in the
-- combat seam. The actors' perks (worldstate/perk_defs.odin) have changed the parts before the first
-- hook. Every kind but armorhit returns false to stop its moment. Hooks run in the order they were
-- added. Only inside OnGameLoaded; they last until
-- the next new game or load.
-- resist is the core Resist hook: a hostile effect's power, cut by each resistance of the target
-- up to its ResistCap. Resist Magic, then the effect's own (GetResistance); a poison's by
-- PoisonResist alone; a disease's not here (disease-resistance).
-- It runs after every mod's hook, so resistance has the last say, as in vanilla. rt.hook("Resist", ...)
-- replaces it there; nil removes it.
resist = function(e)
  local src, has_tag = e.source, world.has_tag
  if not has_tag(e.effect, "hostile") then return end
  if has_tag(src, "ignore_resist") or has_tag(src, "disease") then return end
  local cap = av_part(e.target, "ResistCap", "value")
  local function keep(name) return 1 - math.min(av_part(e.target, name, "value"), cap) / 100 end
  if has_tag(src, "poison") then
    e.m.mult = e.m.mult * keep("PoisonResist")
    return
  end
  e.m.mult = e.m.mult * keep("MagicResist")
  local own = world.MagicEffect.GetResistance(e.effect)
  if own ~= "" and own ~= "MagicResist" then e.m.mult = e.m.mult * keep(own) end
end

function rt.hook(name, def)
  if not game_loading then error("rt.hook outside OnGameLoaded", 2) end
  add_hook(name, def)
end

-- rt.faction(name, def) makes a faction at runtime, or gets the one called `name` unchanged. It is
-- game state from then on, saved whole; change it through the Faction natives. def may hold:
--   flags = {"track_crime", "ignore_trespass", ...}
--   crime = {murder =, assault =, trespass =, pickpocket =, steal_multiplier =, escape =,
--            werewolf =, arrest = bool, attack_on_detect = bool}
--   jail, follower_wait, stolen_chest, player_chest, crime_group, jail_outfit = forms
--   ranks = {"Novice", "Master"}  -- rank 0 first
--   relations = {{faction =, reaction = "enemy" | "ally" | "friend" | "neutral", modifier =,
--                 mutual = true}}  -- mutual (the default) sets the other faction's side too
local FACTION_FORMS = { jail = true, follower_wait = true, stolen_chest = true, player_chest = true, crime_group = true, jail_outfit = true }
function rt.faction(name, def)
  local d = {}
  for k, v in pairs(def or {}) do d[k] = FACTION_FORMS[k] and form_of(v) or v end
  if d.relations then
    local rs = {}
    for i, r in pairs(d.relations) do rs[i] = { faction = form_of(r.faction), reaction = r.reaction, modifier = r.modifier, mutual = r.mutual } end
    d.relations = rs
  end
  return __faction(name, d)
end

-- rt.stolen_mark(item, marks) says whether a theft marks `item` stolen, over the engine's rule (a
-- unit worth more than the iStolenMarkMaxValue GMST, 5 by default; gold never): false for a mod's
-- currency, true for a cheap item a quest must track. Only inside OnGameLoaded; it lasts until the
-- next new game or load.
function rt.stolen_mark(item, marks)
  if not game_loading then error("rt.stolen_mark outside OnGameLoaded", 2) end
  __stolen_mark(form_of(item), marks)
end

-- rt.level_up_choice(name, { AV = "formula", ... }) adds or replaces a level-up choice: each formula
-- of `level` (the new level) goes onto that actor value's capacity for good. Only inside
-- OnGameLoaded; the last one wins.
function rt.level_up_choice(name, changes)
  if not game_loading then error("rt.level_up_choice outside OnGameLoaded", 2) end
  __level_up_choice(name, changes)
end

-- rt.formula(name, src) replaces one of the engine's named formulas (worldstate.FORMULAS) with a
-- string of math over its variables. Only inside OnGameLoaded; the last one wins.
function rt.formula(name, src)
  if not game_loading then error("rt.formula outside OnGameLoaded", 2) end
  __formula(name, src)
end

-- rt.zone(def) makes a volume at a ref's place and returns its ref, which hears OnTriggerEnter and
-- OnTriggerLeave like an authored trigger and goes when deleted or when its lifetime runs out:
--   rt.zone { at = ref, shape = { sphere = radius } or { box = { x, y, z } }, lifetime = seconds,
--             form = its base (for scripts, and the limit), limit = n (the oldest of this form and
--             caster go), caster = ref, spell = ref, every = seconds, burst = radius, follow = ref }
-- With a spell it casts on each actor inside that is hostile to the caster (every actor with no
-- caster): on entry, then every `every` seconds; with no `every` it fires once, at the first such
-- actor, on each within `burst`, and goes (a rune). With `follow` it moves with that ref (a cloak).
function rt.zone(def)
  if type(def.shape) ~= "table" or def.at == nil then error("rt.zone needs at and shape", 2) end
  def.at, def.form = form_of(def.at), def.form and form_of(def.form)
  def.caster, def.spell = def.caster and form_of(def.caster), def.spell and form_of(def.spell)
  def.follow = def.follow and form_of(def.follow)
  return make_zone(def)
end

-- rt.spawn_hazard(effect) makes the hazard a Spawn Hazard effect names where its target stands, with
-- its caster, and returns its zone (nil when it names none).
function rt.spawn_hazard(effect) return spawn_hazard(form_of(effect)) end

-- rt.seed_spell(owner, spell) puts a spell on a race's or an NPC_'s records' list, for every actor
-- of it; rt.unseed_spell(owner, spell) takes one off. Only inside OnGameLoaded: they last until the
-- next new game or load, like a record edit. A plugin's record edit is the better tool; they say so.
local function seed_spell(name, owner, spell, change)
  if not game_loading then error("rt." .. name .. " outside OnGameLoaded", 3) end
  warn_once(name, "rt." .. name .. ": prefer editing the RACE or NPC_ spell list (SPLO) in a plugin")
  __seed_spell(form_of(owner), form_of(spell), change)
end

function rt.seed_spell(owner, spell) seed_spell("seed_spell", owner, spell, 1) end
function rt.unseed_spell(owner, spell) seed_spell("unseed_spell", owner, spell, -1) end

-- ── saves ───────────────────────────────────────────────────────────────────

local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or is_instance(a) or is_instance(b) then
    return rawequal(form_of(a), form_of(b))
  end
  if getmetatable(a) ~= getmetatable(b) or #a ~= #b then return false end
  for i = 1, #a do
    if not rawequal(form_of(a[i]), form_of(b[i])) then return false end
  end
  if is_array(a) then return true end
  for k, e in pairs(a) do
    if not rawequal(e, b[k]) then return false end
  end
  return true
end

-- rt.save_vars calls emit(form) for every form with scripts, then emit(form, script, member,
-- value, length) for each member that differs from its start value, nil when it was cleared. An array
-- arrives as a table of forms and scalars with its length, a vec3 as three floats, a stage as its name.
function rt.save_vars(emit)
  for form, per in pairs(instances) do
    emit(form)
    for script, inst in pairs(per) do
      for name in pairs(inst.class.__specs) do
        local v = inst.vars[name]
        if not same(v, inst.base[name]) then
          if is_array(v) then
            local out = {}
            for i = 1, #v do out[i] = form_of(v[i]) end
            emit(form, script, name, out, #v)
          elseif is_vec3(v) then
            emit(form, script, name, { v.x, v.y, v.z }, 3)
          elseif is_stage(v) then
            emit(form, script, name, v.name)
          else
            emit(form, script, name, form_of(v))
          end
        end
      end
    end
  end
end

-- rt.quest_var is a quest script member for a condition (GetVMQuestVariable): the first instance,
-- in the order they were made, that has it, as a number. nil when none has an int, float or bool.
function rt.quest_var(form, name)
  for _, inst in ipairs(ordered[form] or {}) do
    local v = inst.vars[name]
    if type(v) == "boolean" then return v and 1 or 0 end
    if type(v) == "number" then return v end
    if v ~= nil then return nil end
  end
end

-- rt.restore_var puts a saved member value back on a form's script instance; an array comes with its
-- length, as rt.save_vars gave it.
function rt.restore_var(form, script, name, value, n)
  local inst = instances[form] and instances[form][script]
  if not inst then return end
  local base = inst.base[name]
  if type(value) == "table" then
    value = is_vec3(base) and rt.vec3(value[1], value[2], value[3]) or rt.as_array(value, n)
  elseif is_stage(base) then
    local st = base.seq[value]
    if not st then
      warn(tostring(inst) .. ": saved stage '" .. tostring(value) .. "' no longer exists, back to " .. base.first)
      st = base.seq[base.first]
    end
    value = st
  end
  inst.vars[name] = value
end

-- rt.reset drops every instance and queued event: a loaded save rebuilds them.
function rt.reset()
  stopped[epoch] = { real = now_real, game = now_game }
  epoch = epoch + 1
  instances = {}
  ordered = {}
  groups = {}
  rates = {}
  ticks = 0
  ticking_list = nil
  queue = {}
end

-- ── properties ──────────────────────────────────────────────────────────────

-- find_prop gives the receiver, then an auto-property's backer or a get/set function.
local function find_prop(recv, lp, kind)
  if is_instance(recv) then
    ensure_flat(recv.class)
    local found = recv.class.__accessors[kind .. lp]
    if type(found) == "string" then return recv, found end
    return found and recv, nil, found
  end
  -- an engine class's own property (GlobalVariable.Value), self being the ref
  local cls = rt.load(class_of(recv))
  local f = cls and lookup(cls, nil, kind .. lp)
  if f then return recv, nil, f end
  for _, inst in ipairs(ordered[recv] or {}) do
    local owner, backer, fn = find_prop(inst, lp, kind)
    if owner then return owner, backer, fn end
  end
end

function rt.get(obj, prop)
  if obj == nil then error("property '" .. prop .. "' read on nil", 2) end
  local lp = low(prop)
  local inst, backer, f = find_prop(obj, lp, "__propget_")
  if backer then return inst.vars[backer] end
  if f then return f(inst) end
  warn_once("get:" .. lp, "no property '" .. prop .. "' on " .. tostring(obj))
  return nil
end

function rt.set(obj, prop, v)
  if obj == nil then error("property '" .. prop .. "' written on nil", 2) end
  local lp = low(prop)
  local inst, backer, f = find_prop(obj, lp, "__propset_")
  if backer then
    inst.vars[backer] = v
  elseif f then
    f(inst, v)
  else
    warn_once("set:" .. lp, "no property '" .. prop .. "' on " .. tostring(obj))
  end
end

return rt
