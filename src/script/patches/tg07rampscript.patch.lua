-- pex: waiting.onactivate efbf44c4
-- The ramp played Trigger01 and waited for "Done" in animating, then went to done and moved Vald
-- to his faction. The event now does that.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Waiting, Animating = rt.state(C, "Waiting"), rt.state(C, "animating")

	function Waiting:OnActivate(akActivator)
		self:GotoState("animating")
		world.Form.RegisterForAnimationEvent(self, self, "Done")
		world.ObjectReference.PlayAnimation(self, "Trigger01")
	end

	function Animating:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Done" then return end
		self:GotoState("done")
		if self.pTG07Done == 0 and world.Quest.IsStageDone(self.pTG07Quest, 48) == false then
			rt.call(self.pTG07Vald, "TryToAddToFaction", self.pTG07ValdFaction)
			self.pTG07Done = 1
		end
	end
end
