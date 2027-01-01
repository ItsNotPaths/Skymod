-- pex: ontriggerenter 7a6d1c41
-- OnTriggerEnter walked startUp through 99/1/2/3/4 across three waits. Now a timer gates the same
-- walk in OnTick. Papyrus called Disable() unconditionally at the end of the run even when Open
-- was false (leaving player controls disabled forever in that case); that quirk is kept as-is.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.twActive = rt.bool(false)
	C.__vars.twT = rt.timer(0.0)

	function C:OnTriggerEnter(akActionRef)
		if akActionRef ~= world.Game.GetPlayer() then return end
		if self.twActive then return end -- a second start is dropped
		self.twActive = true
		self.startUp = 99
		self.twT = self.waitTimeBeforeStart -- fresh wait: twT idles until the next trigger
	end

	function C:OnTick()
		if not self.twActive or self.twT > 0 then return end
		if self.startUp == 99 then
			self.startUp = 1
			world.Game.ForceFirstPerson()
			world.Game.DisablePlayerControls(true, true, true, true, true, true, true, false, 0)
			world.Actor.PlayIdle(world.Game.GetPlayer(), self.pIdlePresentSkeletonKey)
			self.startUp = 2
			self.twT = self.twT + self.waitTimeForFloor
			return
		end
		if self.startUp == 2 then
			if self.Open then
				world.ObjectReference.Disable(self.anders, true)
				if self.TrapDoor then world.ObjectReference.PlayAnimation(self.TrapDoor, "open") end
				if self.TrapDoorCap then world.ObjectReference.Enable(self.TrapDoorCap, 1) end
				self.startUp = 3
				self.twT = self.twT + self.waitTimeForFall
				return
			end
			world.ObjectReference.Disable(self, false) -- Open false: Papyrus falls straight to disable(), controls stay off
			self.twActive = false
			return
		end
		world.Game.EnablePlayerControls(true, true, true, true, true, true, true, true, 0)
		self.startUp = 4
		world.ObjectReference.Disable(self, false)
		self.twActive = false
	end
end
