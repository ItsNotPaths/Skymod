-- pex: pulledposition.onactivate 30f2ccce
-- The first lever waited for the Vampire Lord's ShiftBack, then both levers played FullPush and
-- waited for FullPushedUp before going to done, with triggerLock held throughout. The lever now
-- waits in busy (which ignores activation, as triggerLock did): OnTick for the shift back's `back`
-- run, then OnAnimationEvent for the push.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Pull = rt.sequence("Idle", "ShiftingBack", "Pushing")
	local P = C.Pull
	C.__vars.pull = P.Idle
	C.__vars.TickRate = rt.float(0.1)
	local Pulled, Busy = rt.state(C, "pulledPosition"), rt.state(C, "busy")

	local function activate_self(self)
		world.ObjectReference.BlockActivation(self, false)
		world.ObjectReference.Activate(self, self, true)
		world.ObjectReference.BlockActivation(self)
	end

	function Pulled:OnActivate(triggerRef)
		if self.triggerLock then return end
		if world.ObjectReference.GetTriggerObjectCount(self.C01CompanionTriggerBox) ~= 0 then return end
		self.triggerLock = true
		self.pull = P.ShiftingBack
		self:GotoState("busy")
		if not self.secondLever then
			world.ObjectReference.SetMotionType(self.myCollBox, 4)
			world.ObjectReference.MoveTo(self.myCollBox, self.dunDustmansCairnTrapScenePrimMarker)
			world.ObjectReference.SetMotionType(self.myCollBox2, 4)
			world.ObjectReference.MoveTo(self.myCollBox2, self.dunDustmansCairnTrapScenePrim2Marker)
			activate_self(self)
			world.Game.DisablePlayerControls(false, true, false, false, false, false, false, false, 0)
			if world.Quest.IsRunning(self.DLC1PlayerVampireQuest) then
				rt.call(rt.cast(self.DLC1PlayerVampireQuest, "DLC1PlayerVampireChangeScript"), "ShiftBack")
			end
		else
			world.Game.EnablePlayerControls()
			world.ObjectReference.MoveTo(self.myCollBox, self.dunDustmansCairnLeverCollMarker)
			world.ObjectReference.MoveTo(self.myCollBox2, self.dunDustmansCairnLeverCollMarker)
			world.ObjectReference.DisableNoWait(self.myCollBox, true)
			world.ObjectReference.DisableNoWait(self.myCollBox2, true)
			activate_self(self)
		end
		self:OnTick()
	end

	function Busy:OnTick()
		if self.pull ~= P.ShiftingBack then return end
		-- only the first lever calls ShiftBack; the second never waits on the shared quest's back field
		if not self.secondLever and rt.cast(self.DLC1PlayerVampireQuest, "DLC1PlayerVampireChangeScript").back.name ~= "Idle" then return end
		self.pull = P.Pushing
		world.Form.RegisterForAnimationEvent(self, self, "FullPushedUp")
		world.ObjectReference.PlayAnimation(self, "FullPush")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if self.pull ~= P.Pushing or akSource ~= self or asEventName ~= "FullPushedUp" then return end
		self.pull = P.Idle
		self:GotoState("done")
		self.triggerLock = false
	end
end
