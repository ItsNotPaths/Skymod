-- pex: fadeout 157ce86f
-- FadeOut stopped the shader, faded the ghost out and disabled it 0.1 s later. Now `fading` is
-- that 0.1 s, nil when idle; the scene fragments wait for it to be nil.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.fading = rt.timer_off()
	local split_tick = C.__fn.ontick

	function C:FadeOut()
		world.EffectShader.Stop(self.GhostShader, self)
		world.Actor.SetAlpha(self, 0, true)
		self.fading = 0.1
	end

	function C:OnTick()
		split_tick(self)
		if self.fading == nil or self.fading > 0 then return end
		self.fading = nil
		world.ObjectReference.Disable(self)
	end
end
