-- pex: ghostflash 270c99e0
-- GhostFlash hid the ghost, waited `time` s, then restored it. Now a timer field, read in OnTick
-- (already ticking for OnDying's split continuation, called first). A second call while one is
-- running is dropped.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.flash_t = rt.timer_off()
	local split_tick = C.__fn.ontick

	function C:GhostFlash(time)
		if self.flash_t ~= nil then return end
		if self.pghostfxshader then world.EffectShader.Stop(self.pghostfxshader, self) end
		world.Actor.SetGhost(self, true)
		self.flash_t = time
	end

	function C:OnTick()
		split_tick(self)
		if self.flash_t == nil or self.flash_t > 0 then return end
		self.flash_t = nil
		world.Actor.SetGhost(self, false)
		world.Actor.SetAlpha(self, 0.3, false)
		if self.pghostfxshader then world.EffectShader.Play(self.pghostfxshader, self, -1.0) end
		self.bflash = false
	end
end
