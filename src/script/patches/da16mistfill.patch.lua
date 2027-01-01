-- pex: waiting.onactivate b021e257
-- OnActivate ran the mist sequence inline: enable feed, wait 0.1, mist01, wait 0.1, mist01a,
-- wait 0.2, then finish. Now a one-shot sequence on the clock, walked from OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local orig_tick = C.__fn.ontick
	C.FillSeq = rt.sequence("Idle", "Feed", "Mist1", "Mist1a", "Done")
	C.__vars.fillstage = C.FillSeq.Idle
	C.__vars.fillsw = rt.stopwatch(0.0)
	local Waiting = rt.state(C, "waiting")
	local S = C.FillSeq

	function Waiting:OnActivate(activateRef)
		if not self.dostuffwithmist then return end
		self.dostuffwithmist = false
		if self.mysoundobject then world.ObjectReference.Enable(self.mysoundobject, self) end
		world.Game.DisablePlayerControls(true, true, false, false, true, true, true, true, 0)
		if self.mistfeed01 then world.ObjectReference.Enable(self.mistfeed01, true) end
		if self.mistfeed02 then world.ObjectReference.Enable(self.mistfeed02, true) end
		self.fillstage = S.Feed
		self.fillsw = 0.0
	end

	function C:OnTick()
		orig_tick(self)
		if self.fillstage == S.Feed then
			if self.fillsw < 0.1 then return end
			if self.mist01 then world.ObjectReference.Enable(self.mist01, true) end
			self.fillsw = self.fillsw - 0.1
			self.fillstage = S.Mist1
		end
		if self.fillstage == S.Mist1 then
			if self.fillsw < 0.1 then return end
			if self.mist01a then world.ObjectReference.Enable(self.mist01a, true) end
			self.fillsw = self.fillsw - 0.1
			self.fillstage = S.Mist1a
		end
		if self.fillstage == S.Mist1a then
			if self.fillsw < 0.2 then return end
			world.Quest.SetCurrentStageID(self.myquest, self.stage)
			self:GotoState("complete")
			self:doCoughing()
			if self.mist02 then world.ObjectReference.Enable(self.mist02, true) end
			if self.mist03 then world.ObjectReference.Enable(self.mist03, true) end
			if self.mist04 then world.ObjectReference.Enable(self.mist04, true) end
			self.fillstage = S.Done
		end
	end
end
