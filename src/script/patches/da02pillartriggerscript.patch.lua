-- pex: turnoff 599ec21a
-- pex: turnon ba9ba57d
-- TurnOn and TurnOff played the shrine animation and waited for PowUp or PowDown before setting
-- AnimState. The script already registers both events on the shrine; the event now sets it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local converted = C.__fn.onanimationevent

	function C:TurnOn()
		rt.call(rt.cast(self.DA02PillarRef, "DefaultSoundControlScript"), "playSoundByName", "ShrineActivate")
		world.ObjectReference.Enable(self.BoethiahBluePulseLightRef)
		world.ObjectReference.PlayAnimation(self.DA02PillarRef, "playanim01")
		world.ObjectReference.PlayAnimation(self.ShrineOfBoethiahRef, "playanim01")
	end

	function C:TurnOff()
		rt.call(rt.cast(self.DA02PillarRef, "DefaultSoundControlScript"), "stopSoundByName", "ShrineActivate")
		world.ObjectReference.Disable(self.BoethiahBluePulseLightRef)
		world.ObjectReference.PlayAnimation(self.DA02PillarRef, "reset")
		world.ObjectReference.PlayAnimation(self.ShrineOfBoethiahRef, "reset")
	end

	function C:OnAnimationEvent(akSource, asEventName)
		if akSource == self.ShrineOfBoethiahRef then
			if asEventName == self.PowUp then self.AnimState = 1 end
			if asEventName == self.PowDown then self.AnimState = 0 end
		end
		converted(self, akSource, asEventName) -- counts again: someone may have left meanwhile
	end
end
