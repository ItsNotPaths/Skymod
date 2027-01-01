-- pex: active.onactivate a2f6616c
-- The lever turned both doors, enabled a blocker and waited for lever 2's push or pull to end,
-- then dropped the blocker and flipped doorState. Now Busy polls lever 2's animation.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.lever_anim = rt.string("")
	C.__vars.TickRate = rt.float(0.1)
	local Active, Busy = rt.state(C, "Active"), rt.state(C, "Busy")

	function Active:OnActivate(triggerRef)
		self:GotoState("Busy")
		local anim = self.doorState and "FullPush" or "FullPull"
		world.ObjectReference.PlayAnimation(self.door01, self.doorState and "RotateClosed" or "RotateOpen")
		world.ObjectReference.PlayAnimation(self.door02, self.doorState and "RotateOpen" or "RotateClosed")
		world.ObjectReference.PlayAnimation(self.Lever01, anim)
		world.ObjectReference.Enable(self.InvisibleCollision)
		self.lever_anim = anim
		world.ObjectReference.PlayAnimation(self.Lever02, anim)
		self:OnTick()
	end

	function Busy:OnTick()
		if self.lever_anim == "" or world.ObjectReference.IsAnimRunning(self.Lever02, self.lever_anim) then return end
		self.lever_anim = ""
		world.ObjectReference.Disable(self.InvisibleCollision)
		self.doorState = not self.doorState
		self:GotoState("Active")
	end
end
