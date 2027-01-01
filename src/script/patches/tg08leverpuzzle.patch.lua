-- pex: complete.onbeginstate 62eb6517
-- pex: pulledposition.onactivate ea19a6b0
-- pex: pushedposition.onbeginstate 9fd24ae8
-- A push waited for FullPushedUp; the pushed lever then polled its partner every 0.2 s for
-- PulledTimerDuration (a real-time deadline) and pulled back, waiting for FullPulledDown. The
-- parent lever's Complete state opened the spears and hid the gate 4 s later. Now the events end
-- the moves and OnTick in pushedPosition and Complete does the polling and the delay.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.pulled_t = rt.timer(0.0)
	C.__vars.gate_t = rt.timer_off()
	C.__vars.TickRate = rt.float(0.2)
	local Pulled, Pushed, Busy, Complete = rt.state(C, "pulledPosition"), rt.state(C, "pushedPosition"), rt.state(C, "busy"), rt.state(C, "Complete")

	function Pulled:OnActivate(triggerRef)
		self:GotoState("busy")
		self.isInPullPosition = false
		world.Form.RegisterForAnimationEvent(self, self, "FullPushedUp")
		world.ObjectReference.PlayAnimation(self, "FullPush")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self then return end
		if asEventName == "FullPushedUp" then
			self:GotoState("pushedPosition")
		elseif asEventName == "FullPulledDown" then
			self:GotoState("pulledPosition")
			self:spinDown()
		end
	end

	function Pushed:OnBeginState()
		self:spinUp()
		self.leverActivated = true
		self.pulled_t = self.PulledTimerDuration
		self:OnTick()
	end

	function Pushed:OnTick()
		if not self.puzzleSolved and self.pulled_t > 0 then
			local pair = rt.cast(self.pairedLever, "TG08LeverPuzzle")
			if self.parentLever and pair.leverActivated then
				pair.puzzleSolved = true
				self.puzzleSolved = true
			end
			if not self.puzzleSolved then return end
		end
		if self.puzzleSolved then return self:GotoState("Complete") end
		self.leverActivated = false
		self:GotoState("busy")
		self.isInPullPosition = true
		world.Form.RegisterForAnimationEvent(self, self, "FullPulledDown")
		world.ObjectReference.PlayAnimation(self, "FullPull")
	end

	function Complete:OnBeginState()
		if not self.parentLever then return end
		world.ObjectReference.Activate(self.poleLinker, self)
		self.gate_t = 4.0
	end

	function Complete:OnTick()
		if self.gate_t == nil or self.gate_t > 0 then return end
		self.gate_t = nil
		world.ObjectReference.Disable(self.TG08BPuzzleGateEnableParent)
	end
end
