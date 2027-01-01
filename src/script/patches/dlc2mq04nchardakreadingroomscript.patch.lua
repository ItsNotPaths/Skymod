-- pex: power.onactivate 1662df5b 8c99e836
-- With power, the room played Stage1 and waited for Ready (done), then showed the book, played
-- Stage2 and set stage 550. If the cell unloaded mid-animation the wait returned false: the
-- same steps ran without going to done. Now Ready, or OnCellDetach, finishes it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Power, Animating = rt.state(C, "power"), rt.state(C, "animating")

	local function finish(self)
		local ref = world.ObjectReference.GetLinkedRef(self)
		if ref then world.ObjectReference.Enable(ref) end
		world.ObjectReference.PlayAnimation(self, "Stage2")
		world.Quest.SetCurrentStageID(self.DLC2MQ04, 550)
	end

	function Power:OnActivate(akActionRef)
		if not rt.get(self.DLC2MQ04, "bReadingRoomPowered") then return end
		self:GotoState("animating")
		world.Form.RegisterForAnimationEvent(self, self, "Ready")
		if not world.ObjectReference.PlayAnimation(self, "Stage1") then finish(self) end
	end

	function Animating:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Ready" then return end
		self:GotoState("done")
		finish(self)
	end

	function Animating:OnCellDetach()
		world.Form.UnregisterForAnimationEvent(self, self, "Ready")
		finish(self)
	end
end
