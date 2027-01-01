-- pex: open.onactivate 75784a85
-- The QA button went waiting, played Trigger01 and waited for "done", then asked which NPC to
-- spawn. The event now asks, and OnTick spawns the answer.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	local Open, Waiting = rt.state(C, "open"), rt.state(C, "waiting")

	function Open:OnActivate(akActivator)
		self:GotoState("waiting")
		world.Form.RegisterForAnimationEvent(self, self, "done")
		world.ObjectReference.PlayAnimation(self, "Trigger01")
	end

	function Waiting:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "done" then return end
		self.asking = true
		world.Message.Show(self.NPCOptions)
	end

	function Waiting:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.NPCOptions)
		if choice < 0 then return world.Message.Show(self.NPCOptions) end
		self.asking = false
		world.ObjectReference.PlaceAtMe(self.SpawnLocation, world.FormList.GetAt(self.NPCList, choice))
		self:GotoState("Open")
	end
end
