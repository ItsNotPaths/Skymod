-- pex: movewater 84fd5f27 82576a74
-- MoveWater ran a straight-line sequence of waits down (11 steps) or up (11 steps), picked by
-- bMoveWaterDown/bCurrentlyUp, then fell into the OTHER guard at the end (Papyrus has two
-- sequential if-blocks, not an else). Now a stopwatch plus a step index walk the same list in
-- OnTick; the tail calls MoveWater() again, which is a no-op unless the flags changed mid-run.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function shake(self, amount) world.Game.ShakeCamera(self, amount, 2.0) end

local function translate_to(self, what, to)
	world.ObjectReference.TranslateTo(what, world.ObjectReference.GetPositionX(to), world.ObjectReference.GetPositionY(to), world.ObjectReference.GetPositionZ(to),
		world.ObjectReference.GetAngleX(to), world.ObjectReference.GetAngleY(to), world.ObjectReference.GetAngleZ(to), 40.0)
end

local function start_rumble(self)
	self.rumbleID = world.Sound.Play(self.QSTUstengravRumble2DLPM, self)
	self:RampRumble(1.0, 10, 1600.0)
end

local function ring(self, i) return self["WaterfallRing0" .. i] end
local function ring_start(self, i) return self["WaterfallRingStart0" .. i] end
local function ring_end(self, i) return self["WaterfallRingEnd0" .. i] end

local DOWN_T = { 0, 1, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
local DOWN = {
	function(self) start_rumble(self); shake(self, 0.3) end,
	function(self) translate_to(self, self.WaterDynamic, self.WaterLower) end,
	function(self) shake(self, 0.4) end,
	function(self) world.ObjectReference.EnableNoWait(self.LightMarker01) end,
	function(self) shake(self, 0.4) end,
	function(self) world.ObjectReference.EnableNoWait(self.LightMarker02) end,
	function(self) shake(self, 0.4) end,
	function(self) world.ObjectReference.EnableNoWait(self.LightMarker03) end,
	function(self) shake(self, 0.3) end,
	function(self) world.ObjectReference.EnableNoWait(self.LightMarker04) end,
	function(self)
		world.Sound.StopInstance(self.rumbleID)
		shake(self, 0.2)
		self.bCurrentlyMoving = false
		self.bCurrentlyUp = false
		self:MoveWater() -- falls through to the Up guard, as Papyrus's second if does
	end,
}

local UP_T = { 0, 1, 2, 3, 4, 6, 8, 10, 12, 14, 15 }
local UP = {
	function(self)
		for i = 1, 4 do world.ObjectReference.MoveTo(ring(self, i), ring_start(self, i)) end
		for i = 1, 4 do world.ObjectReference.EnableNoWait(ring(self, i)) end
		world.ObjectReference.DisableNoWait(self.LightMarker04)
	end,
	function(self)
		world.ObjectReference.EnableNoWait(self.WaterfallMarker01)
		world.ObjectReference.DisableNoWait(self.LightMarker03)
	end,
	function(self) world.ObjectReference.DisableNoWait(self.LightMarker02) end,
	function(self)
		world.ObjectReference.DisableNoWait(self.LightMarker01)
		start_rumble(self)
		shake(self, 0.3)
	end,
	function(self)
		for i = 1, 4 do translate_to(self, ring(self, i), ring_end(self, i)) end
		translate_to(self, self.WaterDynamic, self.WaterUpper)
	end,
	function(self) shake(self, 0.4) end,
	function(self) shake(self, 0.4) end,
	function(self) shake(self, 0.4) end,
	function(self) shake(self, 0.3) end,
	function(self)
		world.ObjectReference.DisableNoWait(self.WaterfallMarker01, false)
		for i = 1, 4 do world.ObjectReference.DisableNoWait(ring(self, i), false) end
		world.Sound.StopInstance(self.rumbleID)
		shake(self, 0.2)
	end,
	function(self)
		self.bCurrentlyMoving = false
		self.bCurrentlyUp = true
		if self.bMoveWaterDown then self:MoveWater() end
	end,
}

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.sw = rt.stopwatch(0.0)
	C.__vars.step = rt.int(0) -- 0 idle, else the index into the running direction's list
	C.__vars.rumbleID = rt.int(0)

	local function run_due(self)
		while self.bCurrentlyMoving do
			local seq, ts = self.bCurrentlyUp and DOWN or UP, self.bCurrentlyUp and DOWN_T or UP_T
			local fn = seq[self.step]
			if not fn or self.sw < ts[self.step] then return end
			self.step = self.step + 1
			fn(self)
		end
	end

	local function start(self)
		self.bCurrentlyMoving = true
		self.sw = 0.0
		self.step = 1
		run_due(self)
	end

	function C:MoveWater()
		if self.bMoveWaterDown and self.bCurrentlyUp and not self.bCurrentlyMoving then
			return start(self)
		end
		if not self.bMoveWaterDown and not self.bCurrentlyUp and not self.bCurrentlyMoving
			and not self.bStopMovingWaterUp then
			start(self)
		end
	end

	function C:OnTick()
		if not self.bCurrentlyMoving then return end
		run_due(self)
	end
end
