-- pex: closed.onactivate 0e6b089f
-- pex: open.onactivate e38377cb
-- pex: open.ontriggerenter 75b86ddc
-- Snapping (a trigger or an activation) waited for Trans01 in Busy; resetting waited for Trans02
-- in Closed. The events now end both; `opening` says a reset is under way.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.opening = rt.bool(false)
	local Closed, Open, Busy = rt.state(C, "Closed"), rt.state(C, "Open"), rt.state(C, "Busy")

	function Closed:OnActivate(TriggerRef)
		if self.opening then return end -- a run happens once
		self.opening = true
		world.Form.RegisterForAnimationEvent(self, self, "Trans02")
		world.ObjectReference.PlayAnimation(self, "Reset01")
	end

	function Closed:OnAnimationEvent(akSource, asEventName)
		if not self.opening or akSource ~= self or asEventName ~= "Trans02" then return end
		self.opening = false
		self:GotoState("Open")
	end

	function Open:OnTriggerEnter(TriggerRef)
		if not self:checkPerks(TriggerRef) then return end
		world.Form.RegisterForAnimationEvent(self, self, "Trans01")
		world.ObjectReference.PlayAnimation(self, "Trigger01")
		rt.call(self.hitBase, "GotoState", "CanHit")
		self:GotoState("Busy")
	end

	function Open:OnActivate(TriggerRef)
		self:GotoState("Busy")
		rt.call(self.hitBase, "GotoState", "CannotHit")
		world.Form.RegisterForAnimationEvent(self, self, "Trans01")
		world.ObjectReference.PlayAnimation(self, "Trigger01")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Trans01" then return end
		rt.call(self.hitBase, "GotoState", "CannotHit")
		self:GotoState("Closed")
	end
end
