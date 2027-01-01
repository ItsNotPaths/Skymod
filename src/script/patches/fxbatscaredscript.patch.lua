-- pex: waiting.ontriggerenter 91a4f24b
-- The player scared the bats: they took off, the handler waited for "End" and then 20-30 s before
-- going back to waiting. Now the event starts that rest as a timer.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.rest = rt.timer_off()
	C.__vars.TickRate = rt.float(1.0)
	local Waiting, Busy = rt.state(C, "waiting"), rt.state(C, "busy")

	function Waiting:OnTriggerEnter(akActionRef)
		if akActionRef ~= world.Game.GetPlayer() then return end
		self:GotoState("busy")
		world.Sound.Play(self.mySFX, self)
		world.Weapon.Fire(self.weapLg, self, self.myAmmo)
		world.Form.RegisterForAnimationEvent(self, self, "End")
		world.ObjectReference.PlayAnimation(self, "MothTakeoff")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "End" or self.rest ~= nil then return end
		self.rest = world.Utility.RandomInt(20, 30)
	end

	function Busy:OnTick()
		if self.rest == nil or self.rest > 0 then return end
		self.rest = nil
		self:GotoState("waiting")
	end
end
