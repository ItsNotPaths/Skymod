-- pex: checkforplayer 8282a0f4
-- pex: forcecollapse 3196ea5a
-- CheckForPlayer polled the trigger every 0.2 s; when the player stood in it, the prince cast and
-- either a pillar fell (wait for the chunk's "impact", then 5 s, then hide it) or a ceiling piece
-- fell (0.5 s, then the prince stops). ForceCollapse waited a random 0.5..8 s, then dropped the
-- piece. Now OnTick in the Falling state walks those steps.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Step = rt.sequence("Idle", "Watching", "Pillar", "Settling", "Ceiling", "Forcing")
	local S = C.Step
	C.__vars.step = S.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Falling = rt.state(C, "Falling")

	local function prince(self) return rt.cast(self.Prince, "Actor") end
	local function link(self, n) return world.ObjectReference.GetLinkedRef(self, self["LinkCustom0" .. n]) end
	local function vars(self) return self.vars end -- CheckForPlayer and ForceCollapse are also bool properties

	function C:CheckForPlayer()
		if world.Quest.IsStageDone(self.myQuest, self.stageToCheck) then return end
		if not self.DebrisWasTriggered then vars(self)["::checkforplayer_var"] = true end
		if self.step ~= S.Idle then return end
		self.step = S.Watching
		self:GotoState("Falling")
		self:OnTick()
	end

	function C:ForceCollapse()
		if self.DebrisWasTriggered then return end
		self.DebrisWasTriggered = true
		self.step = S.Forcing
		self.t = world.Utility.RandomFloat(0.5, 8)
		self:GotoState("Falling")
	end

	local function done(self)
		self.step = S.Idle
		self:GotoState("")
	end

	local function collapse(self)
		if self.DebrisController then world.ObjectReference.Activate(self.DebrisController, self) end
		self.DebrisWasTriggered = true
		local p = prince(self)
		world.Actor.SetSubGraphFloatVariable(p, "ftoggleBlend", 1.0)
		world.VisualEffect.Play(self.DLC01_SunAuraCloakEffect, p)
		world.Actor.PlayIdle(p, link(self, 3) and self.PrinceBigCast or self.PrinceCast)
		world.Game.ShakeCamera(self, 0.3, 1)
		if link(self, 3) then
			world.Form.RegisterForAnimationEvent(self, link(self, 3), "impactFloor")
			local pos = self.PillarPosition
			if pos >= 1 and pos <= 4 then
				world.Sound.Play(self.QSTFalmerBossColumnDestruction2D, self)
				world.ObjectReference.PlayAnimation(link(self, 3), "anim" .. pos)
				local ref = link(self, 2)
				if ref then world.ObjectReference.PlayAnimation(ref, "anim" .. pos) end
			end
			self.step = S.Pillar
		else
			if link(self, 4) then world.ObjectReference.Enable(link(self, 4)) end
			if link(self, 5) then world.ObjectReference.Enable(link(self, 5)) end
			world.Form.RegisterForAnimationEvent(self, link(self, 2), "stage1State_to_stage2State")
			local ref = link(self, 2)
			if ref then world.ObjectReference.PlayAnimation(ref, "Stage2") end
			self.step = S.Ceiling
			self.t = 0.5
		end
	end

	function Falling:OnTick()
		if self.t > 0 then return end
		if self.step == S.Watching then
			if self.DebrisWasTriggered or not vars(self)["::checkforplayer_var"] then return done(self) end
			if world.Quest.IsStageDone(self.myQuest, self.stageToCheck) then return end -- Papyrus kept looping here
			if world.ObjectReference.GetTriggerObjectCount(self) > 0 then collapse(self) end
		elseif self.step == S.Pillar then
			local pillar = link(self, 2)
			if pillar and world.ObjectReference.IsAnimRunning(pillar, "anim" .. self.PillarPosition) then return end
			local p = prince(self)
			world.Actor.PlayIdle(p, self.PrinceBigCastEnd)
			local ref = world.ObjectReference.GetLinkedRef(self)
			if ref then world.ObjectReference.PlaceAtMe(ref, self.DLC1SnowElfColumnHavokExplosion) end
			world.Sound.Play(self.FXRumbleFalmerBoss2D, self)
			world.Game.ShakeCamera(self, 0.5, 1)
			world.Game.ShakeController(0.5, 0.5, 1)
			ref = world.ObjectReference.GetLinkedRef(self)
			if ref then world.ObjectReference.KnockAreaEffect(ref, 1, 1024) end
			world.VisualEffect.Stop(self.DLC01_SunAuraCloakEffect, p)
			world.Actor.SetSubGraphFloatVariable(p, "ftoggleBlend", 0.0)
			self.step = S.Settling
			self.t = 5.0
		elseif self.step == S.Settling then
			local ref = link(self, 3)
			if ref then world.ObjectReference.Disable(ref, true) end
			done(self)
		elseif self.step == S.Ceiling then
			world.VisualEffect.Stop(self.DLC01_SunAuraCloakEffect, prince(self))
			world.Actor.SetSubGraphFloatVariable(prince(self), "ftoggleBlend", 0.0)
			done(self)
		elseif self.step == S.Forcing then
			if link(self, 2) then world.ObjectReference.PlayAnimation(link(self, 2), "Stage2") end -- nothing followed its wait
			done(self)
		end
	end
end
