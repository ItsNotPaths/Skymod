-- pex: waitingforhit.onhit b8a87dd8
-- The first hit opened the valve, waited for "done" and then activated the linked steam. The
-- event now activates it, in the BeenHit state the hit left it in.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.vented = rt.bool(false)
	local Waiting, BeenHit = rt.state(C, "WaitingForHit"), rt.state(C, "BeenHit")

	function Waiting:OnHit(akAggressor, akSource, akProjectile, abPowerAttack, abSneakAttack, abBashAttack, abHitBlocked)
		self:GotoState("BeenHit")
		world.Form.RegisterForAnimationEvent(self, self, "done")
		world.ObjectReference.PlayAnimation(self, "open")
	end

	function BeenHit:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "done" or self.vented then return end
		self.vented = true
		world.Form.UnregisterForAnimationEvent(self, self, "done")
		local ref = world.ObjectReference.GetLinkedRef(self, self.LinkKeyword)
		if ref then world.ObjectReference.Activate(ref, self) end
	end
end
