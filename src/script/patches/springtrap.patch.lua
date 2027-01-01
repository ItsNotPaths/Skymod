-- pex: active.onbeginstate 035eb792
-- Entering Active fired the spring and waited for "reset" in DoNothing. The event now ends it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Active, DoNothing = rt.state(C, "Active"), rt.state(C, "DoNothing")

	function Active:OnBeginState()
		self:GotoState("DoNothing")
		world.Weapon.Fire(self.pressEffect, self)
		world.ObjectReference.Activate(self, self)
		local who = self.lastTriggerRef
		local springImpulse = 30 * world.ObjectReference.GetMass(who)
		if rt.cast(who, "Actor") then
			world.ObjectReference.PushActorAway(self, rt.cast(who, "Actor"), 10)
		else
			world.ObjectReference.ApplyHavokImpulse(who, 0.0, 0.0, 1.0, springImpulse)
		end
		world.Form.RegisterForAnimationEvent(self, self, "reset")
		world.ObjectReference.PlayAnimation(self, "trigger")
	end

	function DoNothing:OnAnimationEvent(akSource, asEventName)
		if akSource == self and asEventName == "reset" then self:GotoState("Inactive") end
	end
end
