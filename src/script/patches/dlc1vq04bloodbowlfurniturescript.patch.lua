-- pex: done.onbeginstate 6f42572a e9afdb00
-- Done played Trigger04, waited for "Done" and 1 s more, then shook the room and set the stage.
-- Now the event starts that second and OnTick in Done ends it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.shake = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)
	local Done = rt.state(C, "Done")

	function Done:OnBeginState()
		world.Form.UnregisterForAnimationEvent(self, self.DLC1SeranaRef, "Trigger04")
		world.Form.RegisterForAnimationEvent(self, self, "Done")
		world.ObjectReference.PlayAnimation(self, "Trigger04")
	end

	function Done:OnAnimationEvent(akSource, asEventName)
		if akSource == self and asEventName == "Done" and self.shake == nil then self.shake = 1.0 end
	end

	function Done:OnTick()
		if self.shake == nil or self.shake > 0 then return end
		self.shake = nil
		world.Game.ShakeController(self.rumbleAmount1, self.rumbleAmount1, self.rumbleDuration)
		world.Game.ShakeCamera(nil, self.cameraShakeAmount1, self.rumbleDuration)
		world.Quest.SetCurrentStageID(self.DLC1VQ04, self.Stage)
	end
end
