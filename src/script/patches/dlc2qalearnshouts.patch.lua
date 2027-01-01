-- pex: open.onactivate db232461
-- The QA button went waiting, played Trigger01 and waited for "done"; for the player it then
-- closed and teaches every word of power in WordList. The event now does that; `presser` is who pressed.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.presser = rt.form("ObjectReference")
	local Open, Waiting = rt.state(C, "open"), rt.state(C, "waiting")

	function Open:OnActivate(akActivator)
		self:GotoState("waiting")
		self.presser = akActivator
		world.Form.RegisterForAnimationEvent(self, self, "done")
		world.ObjectReference.PlayAnimation(self, "Trigger01")
	end

	function Waiting:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "done" or not self.presser then return end
		local player = world.Game.GetPlayer()
		local presser = self.presser
		self.presser = nil
		if presser ~= player then return end -- stays waiting, as before
		world.ObjectReference.PlayAnimation(self, "Close")
		while self.currentIndex < self.formSize do
			local word = rt.cast(world.FormList.GetAt(self.WordList, self.currentIndex), "WordOfPower")
			world.Game.TeachWord(word)
			world.Game.UnlockWord(word)
			self.currentIndex = self.currentIndex + 1
		end
		self:GotoState("Close")
	end
end
