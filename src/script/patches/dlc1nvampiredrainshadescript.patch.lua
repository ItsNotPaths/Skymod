-- pex: createashpile 43730c17
-- pex: ondying e48d9cce
-- OnDying exploded the victim, burned it to ash for fDelayEnd (unless immune), waited 0.1 s and
-- raised the necro lord. Now OnTick in the Burning state walks those steps.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Step = rt.sequence("Idle", "Burning", "Rising")
	local S = C.Step
	C.__vars.step = S.Idle
	C.__vars.step_t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05)
	local Burning = rt.state(C, "Burning")

	local function immune(self)
		local list = self.pDisintegrationMainImmunityList
		if not list then return false end
		local base = rt.cast(world.ObjectReference.GetBaseObject(self.victim), "ActorBase")
		if not base then return false end
		self.VictimRace = world.ActorBase.GetRace(base)
		return world.FormList.HasForm(list, self.VictimRace) or world.FormList.HasForm(list, base)
	end

	-- starts the burn; the finish runs in OnTick
	function C:createAshPile()
		self.TargetIsImmune = immune(self)
		if self.TargetIsImmune then return false end
		local v = self.victim
		world.Actor.Kill(v, world.Game.GetPlayer())
		world.Actor.SetCriticalStage(v, rt.get(v, "CritStage_DisintegrateStart"))
		if self.pGhostDeathFXShader then world.EffectShader.Play(self.pGhostDeathFXShader, v, self.ShaderDuration) end
		world.Actor.SetAlpha(v, 0.0, true)
		world.Actor.AttachAshPile(v, self.pDefaultAshPileGhost)
		return true
	end

	function C:OnDying(akkiller)
		if self.step ~= S.Idle then return end
		world.ObjectReference.PlaceAtMe(self.victim, self.necroExplosion)
		self:GotoState("Burning")
		if self:createAshPile() then
			self.step = S.Burning
			self.step_t = self.fDelayEnd
		else
			self.step = S.Rising
			self.step_t = 0.1
		end
	end

	function Burning:OnTick()
		if self.step_t > 0 then return end
		local v = self.victim
		if self.step == S.Burning then
			if self.pGhostDeathFXShader then world.EffectShader.Stop(self.pGhostDeathFXShader, v) end
			if self.bSetAlphaZero then world.Actor.SetAlpha(v, 0.0, true) end
			world.Actor.SetCriticalStage(v, rt.get(v, "CritStage_DisintegrateEnd"))
			self.step = S.Rising
			self.step_t = self.step_t + 0.1
		elseif self.step == S.Rising then
			self.step = S.Idle
			world.ObjectReference.PlaceAtMe(v, self.necroLord)
			self:GotoState("")
		end
	end
end
