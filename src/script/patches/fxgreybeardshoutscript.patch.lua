-- pex: goaway 75b3e5e2
-- GoAway polled its own state until "playing" ended, then went "goingaway", played the leave
-- animation, and waited 1.5s before removing the crossfade. Both waits are now timers on the
-- class's existing OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local split_tick = C.__fn.ontick
	C.__vars.goAwayPending = rt.bool(false)
	C.__vars.crossfadeT = rt.timer_off() -- nil: no crossfade wait pending
	C.__vars.TickRate = rt.float(0.5)

	function C:GoAway()
		if self.goAwayPending or self.crossfadeT ~= nil then return end -- a second start is dropped
		self.goAwayPending = true
	end

	function C:OnTick()
		split_tick(self)
		if self.goAwayPending and self:GetState() ~= "playing" then
			self.goAwayPending = false
			self:GotoState("goingaway")
			if self.learnwordfadeloop02 then world.ImageSpaceModifier.ApplyCrossFade(self.learnwordfadeloop02, 0.5) end
			world.ObjectReference.PlayAnimation(self, "Away")
			self.crossfadeT = 1.5
			return
		end
		if self.crossfadeT == nil or self.crossfadeT > 0 then return end
		self.crossfadeT = nil
		world.ImageSpaceModifier.RemoveCrossFade(0.5)
	end
end
