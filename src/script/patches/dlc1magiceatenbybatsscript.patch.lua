-- pex: decalspray a9d5324d
-- pex: oneffectfinish 7d68bfc9
-- On a dead target, OnEffectFinish played the bats, waited 0.4 s, then sprayed blood twice
-- (impulse, 0.28 s, impulse, 0.38 s), stopped the splats and held the effect 5 s. Now OnTick
-- walks the spray; `sprays` counts the ones left. The closing 5 s hold did nothing and is gone.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Spray = rt.sequence("Idle", "Delay", "First", "Second")
	local S = C.Spray
	C.__vars.spray = S.Idle
	C.__vars.spray_t = rt.timer(0.0)
	C.__vars.sprays = rt.int(0)
	C.__vars.bleeder = rt.form("Actor")
	C.__vars.vx = rt.float(0.0)
	C.__vars.vy = rt.float(0.0)
	local split_tick = C.__fn.ontick

	local function first(self)
		local rnd = function() return world.Utility.RandomFloat(-0.6, 0.6) end
		self.vx, self.vy = rnd(), rnd()
		world.ObjectReference.ApplyHavokImpulse(self.bleeder, self.vx, self.vy, 0.7, 50.0)
		world.ObjectReference.PlayImpactEffect(self.bleeder, self.BloodSprayBleedImpactSetRed, "MagicEffectsNode", self.vx, self.vy, -0.9, 512, false, false)
		self.spray = S.First
		self.spray_t = self.spray_t + 0.28
	end

	function C:DecalSpray(BleedingActor, xTimes)
		if self.sprays > 0 then return end -- a second start during a spray is dropped
		self.bleeder = BleedingActor
		self.sprays = xTimes
		if xTimes > 0 then self.spray_t = 0.0 first(self) end
	end

	function C:OnEffectFinish(Target, Caster)
		self.bleeder = Target
		if not world.Actor.IsDead(Target) then return world.EffectShader.Stop(self.DLC1BatsEatenBloodSplats, Target) end
		world.VisualEffect.Play(self.DLC1VampireBatsVFX, Target, 1.0, Caster)
		world.EffectShader.Play(self.DLC1VampBatsEatenByBatsSkinFXS, Target, 5.0)
		self.spray = S.Delay
		self.spray_t = 0.4
	end

	local function spray_tick(self)
		if self.spray == S.Idle or self.spray_t > 0 then return end
		if self.spray == S.Delay then
			self.sprays = 2
			first(self)
		elseif self.spray == S.First then
			world.ObjectReference.ApplyHavokImpulse(self.bleeder, self.vy, self.vx, 0.7, 45.0)
			self.spray = S.Second
			self.spray_t = self.spray_t + 0.38
		else
			self.sprays = self.sprays - 1
			if self.sprays > 0 then return first(self) end
			self.spray = S.Idle
			world.EffectShader.Stop(self.DLC1BatsEatenBloodSplats, self.bleeder)
		end
	end

	function C:OnTick()
		split_tick(self)
		spray_tick(self)
	end
end
