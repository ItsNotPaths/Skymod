-- pex: solved ac73db5f
-- pex: onactivate a3bd85f6
-- With all rings placed, the hand hid them, closed the relic (waiting for its animation), opened a
-- small portal, and 0.33 s later made four ghost skulls that circled (3.25 s), rose (2 s), flew to
-- the summon marker (0.5 s), vanished into a portal, and 0.33 s later set stage 75. Now a Solving
-- state steps those; the skulls are fields. Activating with the ring item asked which name it was;
-- the event now asks, and OnTick reads the pick, frees the matching finger, and checks the hand.
local rt = require('skymod.rt')
local world = require('skymod.world')

-- button index -> the finger it names, and the questscript flag it frees
local NAMES = {
	[0] = { finger = 2, flag = "TreoyFreed" },
	[1] = { finger = 1, flag = "KatarinaFreed" },
	[2] = { finger = 4, flag = "PithiFreed" },
	[3] = { finger = 3, flag = "BalwenFreed" },
}

-- skull -> its offset from the first skull and its angle while it circles, then its angle while it rises
local SKULLS = {
	{ x = -56.0, y = 0.0, circle = 180, rise = 0 },
	{ x = 0.0, y = 56.0, circle = -90, rise = 90 },
	{ x = 56.0, y = 0.0, circle = 360, rise = 180 },
	{ x = 0.0, y = -56.0, circle = 90, rise = -90 },
}

return function(C)
	C.Step = rt.sequence("Idle", "Closing", "Portal", "Circling", "Rising", "Flying", "Summoned")
	local S = C.Step
	C.__vars.step = S.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05)
	C.__vars.asking = rt.bool(false)
	for i = 1, 4 do C.__vars["skull" .. i] = rt.form("ObjectReference") end
	local Solving = rt.state(C, "Solving")

	local function each_skull(self, f)
		for i, spec in ipairs(SKULLS) do
			local skull = self["skull" .. i]
			if skull then f(skull, spec) end
		end
	end

	local function checkSolved(self)
		local q = self.questscript
		if rt.get(q, "BalwenFreed") and rt.get(q, "TreoyFreed") and rt.get(q, "KatarinaFreed") and rt.get(q, "PithiFreed") then self:solved() end
	end

	function C:OnActivate(actronaut)
		if self.asking then return end -- a call while it waits is dropped
		if world.ObjectReference.GetItemCount(world.Game.GetPlayer(), self.myRingItem) < 1 then return checkSolved(self) end
		self.asking = true
		if self.dunMiddenNamesMenuMSG then world.Message.Show(self.dunMiddenNamesMenuMSG) end
	end

	function C:OnTick()
		if not self.asking then return end
		local menu = self.dunMiddenNamesMenuMSG
		local i = menu and world.Message.Answer(menu) or 4
		if i < 0 then return world.Message.Show(menu) end
		self.asking = false
		local pick = i ~= 4 and NAMES[i]
		if pick and self.fingerNumber == pick.finger then
			rt.set(self.questscript, pick.flag, true)
			self:solveMe()
		end
		checkSolved(self)
	end

	function C:solved()
		if self.step ~= S.Idle then return end
		if self.myRing then world.ObjectReference.Disable(self.myRing) end
		if self.otherRingA then world.ObjectReference.Disable(self.otherRingA) end
		if self.otherRingB then world.ObjectReference.Disable(self.otherRingB) end
		if self.otherRingC then world.ObjectReference.Disable(self.otherRingC) end
		if self.relic then world.ObjectReference.PlayAnimation(self.relic, "close") end
		self.step = S.Closing
		self:GotoState("Solving")
	end

	function Solving:OnTick()
		if self.step == S.Closing then
			if self.relic and world.ObjectReference.IsAnimRunning(self.relic, "close") then return end
			local portal = self.palmMarker and world.ObjectReference.PlaceAtMe(self.palmMarker, self.summonTargetFXActivator)
			if portal then world.ObjectReference.SetScale(portal, 0.2) end
			self.step = S.Portal
			self.t = 0.33
		elseif self.t > 0 then
			return
		elseif self.step == S.Portal then
			local palm = self.palmMarker
			for i = 1, 4 do self["skull" .. i] = palm and world.ObjectReference.PlaceAtMe(palm, self.BoneHumanSkullStatic) end
			local a = self.skull1
			each_skull(self, function(skull, spec)
				if self.GhostFXShader then world.EffectShader.Play(self.GhostFXShader, skull) end
				if a then world.ObjectReference.TranslateTo(skull, world.ObjectReference.GetPositionX(a) + spec.x, world.ObjectReference.GetPositionY(a) + spec.y, world.ObjectReference.GetPositionZ(a), self:fr(), self:fr(), spec.circle, 15.0) end
			end)
			self.step = S.Circling
			self.t = self.t + 3.25
		elseif self.step == S.Circling then
			local a = self.skull1
			each_skull(self, function(skull, spec)
				if a then world.ObjectReference.TranslateTo(skull, world.ObjectReference.GetPositionX(a), world.ObjectReference.GetPositionY(a), world.ObjectReference.GetPositionZ(a) + 96.0, self:fr(), self:fr(), spec.rise, 25.0) end
			end)
			self.step = S.Rising
			self.t = self.t + 2.0
		elseif self.step == S.Rising then
			local m = self.summonMarker
			if m then each_skull(self, function(skull) world.ObjectReference.TranslateTo(skull, world.ObjectReference.GetPositionX(m), world.ObjectReference.GetPositionY(m), world.ObjectReference.GetPositionZ(m), 0, 0, 0, 750.0) end) end
			self.step = S.Flying
			self.t = self.t + 0.5
		elseif self.step == S.Flying then
			each_skull(self, function(skull) world.ObjectReference.Disable(skull) end)
			if self.summonMarker then world.ObjectReference.PlaceAtMe(self.summonMarker, self.summonTargetFXActivator) end
			self.step = S.Summoned
			self.t = self.t + 0.33
		elseif self.step == S.Summoned then
			self.step = S.Idle
			self:GotoState("")
			if self.dunMidden01QST then world.Quest.SetCurrentStageID(self.dunMidden01QST, 75) end
		end
	end
end
