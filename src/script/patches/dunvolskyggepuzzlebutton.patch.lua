-- pex: waiting.onactivate f3a071f5
-- A press checked the sequence, pulled the button and waited for "Reset". A right press then, if
-- it was the last, locked every button and opened the doors 1 s later; a wrong one reset the
-- lights and fired the next failure. Now "Reset" continues it; `correct` says which press it was.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.correct = rt.bool(false)
	C.__vars.doors = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)
	local Waiting, Busy, Done = rt.state(C, "waiting"), rt.state(C, "busy"), rt.state(C, "done")

	local function unlight(self, button)
		if rt.call(rt.get(button, "myEnableMarker"), "IsEnabled") then
			world.Sound.Play(rt.get(self.myLinkedRef, "myFailSound"), rt.get(button, "mySoundMarker"))
			world.ObjectReference.DisableNoWait(rt.get(button, "myEnableMarker"), 1)
		end
	end

	function Waiting:OnActivate(triggerRef)
		self:GotoState("busy")
		local control = self.myLinkedRef
		self.correct = self.buttonNumber - rt.get(control, "numPuzzleButtonsSolved") == 1
		if self.correct then
			rt.set(control, "numPuzzleButtonsSolved", rt.get(control, "numPuzzleButtonsSolved") + 1)
			world.Sound.Play(rt.get(control, "mySuccessSound"), self.mySoundMarker)
			if self.myEnableMarker then world.ObjectReference.EnableNoWait(self.myEnableMarker, 1) end
		else
			rt.set(control, "puzzleSolved", false)
			rt.set(control, "numPuzzleButtonsSolved", 0)
			for i = 1, 3 do unlight(self, self["myButton0" .. i]) end
		end
		world.Form.RegisterForAnimationEvent(self, self, "Reset")
		world.ObjectReference.PlayAnimation(self, "Pull")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Reset" then return end
		local control = self.myLinkedRef
		if self.correct then
			if rt.get(control, "numPuzzleButtonsSolved") == rt.get(control, "numOfPuzzleButtons") then
				self:GotoState("done")
				for i = 1, 3 do rt.call(self["myButton0" .. i], "GotoState", "done") end
				rt.set(control, "puzzleSolved", true)
				world.ObjectReference.EnableNoWait(rt.get(control, "myLightMarker"), 1)
				world.Sound.Play(rt.get(control, "mySuccessSound"), rt.get(control, "mySoundMarker01"))
				self.doors = 1.0
			end
		else
			local light = self.myEnableMarker
			if light and rt.call(light, "IsEnabled") then
				world.Sound.Play(rt.get(control, "myFailSound"), self.mySoundMarker)
				world.ObjectReference.DisableNoWait(light, 1)
			else
				world.Sound.Play(rt.get(control, "myFailSoundNoLight"), self.mySoundMarker)
			end
			local n = rt.get(control, "refActOnFailureCounter")
			if n <= 3 then
				world.ObjectReference.Activate(rt.get(control, "refActOnFailure0" .. (n + 1)), control)
				rt.set(control, "refActOnFailureCounter", n + 1)
			end
		end
		if not rt.get(control, "puzzleSolved") then self:GotoState("waiting") end
	end

	function Done:OnTick()
		if self.doors == nil or self.doors > 0 then return end
		self.doors = nil
		local control = self.myLinkedRef
		rt.call(rt.get(control, "myDoor01"), "SetOpen", true)
		rt.call(rt.get(control, "myDoor02"), "SetOpen", true)
		world.ObjectReference.Enable(rt.get(control, "myMusicMarker"))
	end
end
