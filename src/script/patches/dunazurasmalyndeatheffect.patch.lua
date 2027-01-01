-- pex: ondeath 24fc1bd4
-- OnDeath ran one of two symmetric ten-step gem sequences (white/black ending), each step a wait
-- then an effect, ending in a fade and a quest stage. A step list plus one timer now walks
-- whichever branch applies.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function play(shaderField, ...)
	local gems = { ... }
	return function(self) for _, g in ipairs(gems) do world.EffectShader.Play(self[shaderField], self[g], -1.0) end end
end

local function steps_for(shaderField, fadeField, stage)
	return {
		{ wait = 2.0, fn = play(shaderField, "gemA") },
		{ wait = 1.5, fn = play(shaderField, "gemB") },
		{ wait = 0.5, fn = play(shaderField, "gemC") },
		{ wait = 0.5, fn = play(shaderField, "gemD") },
		{ wait = 1.0, fn = play(shaderField, "gemE", "gemF") },
		{ wait = 1.0, fn = play(shaderField, "gemG", "gemH") },
		{ wait = 1.5, fn = play(shaderField, "gemI", "gemJ") },
		{ wait = 1.0, fn = play(shaderField, "gemK") },
		{ wait = 2.5, fn = function(self) world.ImageSpaceModifier.Apply(self[fadeField], 1.0) end },
		{ wait = 2.75, fn = function(self) world.Quest.SetCurrentStageID(self.DA01, stage) end },
	}
end

return function(C)
	C.__vars.deStep = rt.int(0) -- 0 idle, else the index into the running branch's steps
	C.__vars.deT = rt.timer(0.0)
	C.__vars.deGood = rt.bool(false)
	local WHITE = steps_for("shaderWhiteFX", "fadeToWhiteIFX", 90)
	local BLACK = steps_for("shaderBlackFX", "fadeToBlackIFX", 95)

	function C:OnDeath(killer)
		if self.deStep > 0 then return end -- a run happens once
		self.deGood = world.Quest.IsStageDone(self.DA01, 70) == 1
		if self.deGood then
			world.EffectShader.Play(self.shaderWhiteFX, self, -1.0)
			world.ObjectReference.Enable(self.goodSound)
			world.ObjectReference.MoveTo(self.portalWhiteFX, self.marker)
			world.ObjectReference.PlayAnimation(self.portalWhiteFX, "playAnim01")
			world.Scene.Start(self.DA01WhiteFXScene)
		else
			world.EffectShader.Play(self.shaderBlackFX, self, -1.0)
			world.ObjectReference.Enable(self.badSound)
			world.ObjectReference.MoveTo(self.portalBlackFX, self.marker)
			world.ObjectReference.PlayAnimation(self.portalBlackFX, "playAnim01")
			world.Scene.Start(self.DA01BlackFXScene)
		end
		self.deStep = 1
		self.deT = (self.deGood and WHITE or BLACK)[1].wait -- fresh wait: deT idles until death
	end

	function C:OnTick()
		if self.deStep <= 0 or self.deT > 0 then return end
		local steps = self.deGood and WHITE or BLACK
		local s = steps[self.deStep]
		s.fn(self)
		self.deStep = self.deStep + 1
		local nxt = steps[self.deStep]
		if not nxt then
			self.deStep = 0
			return
		end
		self.deT = self.deT + nxt.wait
	end
end
