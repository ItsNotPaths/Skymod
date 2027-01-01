-- pex: onupdate 9d9a64ba
-- OnUpdate without waits: Wait(0.5), AddDependent + idle(s), then Wait(2) or Wait(5) for the
-- player, then clean up.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Chop = rt.sequence("Idle", "Settling", "Chopping")

local function T(self, s) world.Debug.Trace("headchop " .. tostring(self.form) .. ": " .. s) end

return function(C)
	C.__vars.chop = Chop.Idle
	C.__vars.chopClock = rt.timer(0.0)
	C.__vars.isPlayer = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)

	function C:OnUpdate()
		if self.executioneeactor == nil or self.executioneractor == nil then return end
		if self.chop ~= Chop.Idle then return end
		self.chop, self.chopClock = Chop.Settling, 0.5
		T(self, "CHOPPING START, settling in 0.5 s")
	end

	local Chopping = rt.state(C, "chopping")
	function Chopping:OnTick()
		if self.chop == Chop.Idle or self.chopClock > 0 then return end
		if self.chop == Chop.Settling then
			local executionee = self.executioneeactor
			local ok = executionee and world.ObjectReference.AddDependentAnimatedObjectReference(executionee, self.executioneractor)
				and world.ObjectReference.AddDependentAnimatedObjectReference(executionee, self.executionguardactor)
			if not ok then world.Debug.Notification("dependence broken.") end
			local victim = rt.cast(executionee, "actor")
			local executioner = rt.cast(self.executioneractor, "actor")
			self.isPlayer = victim == world.Game.GetPlayer()
			if self.isPlayer then
				if not (executioner and world.Actor.PlayIdle(executioner, self.playeranimidle)) then T(self, "executioner play idle failed") end
				if not (victim and world.Actor.PlayIdle(victim, self.playeranimidle)) then T(self, "player play idle failed") end
				self.chop, self.chopClock = Chop.Chopping, 5.0
			else
				if not (victim and world.Actor.PlayIdle(victim, self.animidle)) then T(self, "play idle failed") end
				self.chop, self.chopClock = Chop.Chopping, 2.0
			end
			T(self, "idle played, clean up next")
		else
			if self.isPlayer then world.Quest.SetCurrentStageID(self.mq101, 98) end
			if self.executioneeactor then
				world.ObjectReference.RemoveDependentAnimatedObjectReference(self.executioneeactor, self.executioneractor)
				world.ObjectReference.RemoveDependentAnimatedObjectReference(self.executioneeactor, self.executionguardactor)
			end
			self.executioneeactor = nil
			self.chop = Chop.Idle
			T(self, "CHOPPING END")
			self:GotoState("readyToChop")
		end
	end
end
