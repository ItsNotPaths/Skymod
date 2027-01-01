-- pex: fragment_20 50b0fb99
-- pex: fragment_21 a4b7b4c8
-- pex: fragment_32 26b611b9
-- Stage 20 summoned the frost boss 2 s after its scene and made it hostile 2 s after the summon
-- ended. Stage 21 ran the ritual: a 2 s charge, the altar's Stage2 animation, a 0.5 s white-out,
-- then the knockdown. Stage 32 banished the boss once the wave's count had finished, and hid
-- it 0.5 s later. Each is a stage here, stepped by OnTick next to the split fragments' ticks.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.F20 = rt.sequence("Idle", "Scene", "Summoning", "Joining")
	C.F21 = rt.sequence("Idle", "Charging", "Ritual", "WhiteOut")
	C.F32 = rt.sequence("Idle", "Counting", "Banishing")
	C.__vars.f20 = C.F20.Idle
	C.__vars.f20_t = rt.timer(0.0)
	C.__vars.f20_boss = rt.form("defaultFakeSummonSpell")
	C.__vars.f21 = C.F21.Idle
	C.__vars.f21_t = rt.timer(0.0)
	C.__vars.f32 = C.F32.Idle
	C.__vars.f32_t = rt.timer(0.0)
	C.__vars.f32_wave = rt.form("DLC1_BF_WaveControllerSCRIPT")
	C.__vars.f32_boss = rt.form("defaultFakeSummonSpell")
	local F20, F21, F32 = C.F20, C.F21, C.F32
	local split_tick = C.__fn.ontick

	local function quest(self) return rt.cast(self, "dlc1_bf_duntempleqstscript") end
	local function player() return world.Game.GetPlayer() end

	-- the first frost boss alias that holds a ref, as each if/elseif chain picked it
	local function boss_alias(self)
		for i = 1, 5 do
			local a = self["Alias_FrostMiniBoss0" .. i]
			if world.ReferenceAlias.GetReference(a) then return a end
		end
	end

	function C:Fragment_20()
		if self.f20 ~= F20.Idle then return end
		world.Scene.Start(quest(self).DLC1_BF_DunTempleQSTScene02)
		self.f20 = F20.Scene
		self.f20_t = 2.0
	end

	local function f20_tick(self)
		if self.f20 == F20.Scene and self.f20_t <= 0 then
			local a = boss_alias(self)
			self.f20_boss = a and world.ReferenceAlias.GetReference(a) or nil
			if self.f20_boss then rt.call(self.f20_boss, "Summon") end
			self.f20 = F20.Summoning
		end
		if self.f20 == F20.Summoning then
			if self.f20_boss and rt.cast(self.f20_boss, "defaultFakeSummonSpell").summoning ~= nil then return end
			if self.f20_boss then world.ObjectReference.MoveToMyEditorLocation(self.f20_boss) end
			self.f20 = F20.Joining
			self.f20_t = 2.0
		elseif self.f20 == F20.Joining and self.f20_t <= 0 then
			self.f20 = F20.Idle
			local a = boss_alias(self)
			if a then rt.call(a, "TryToAddToFaction", quest(self).DaedraFaction) end
			world.GlobalVariable.SetValue(quest(self).DLC1VampireLordDisallow, 1)
		end
	end

	function C:Fragment_21()
		if self.f21 ~= F21.Idle then return end
		local q = quest(self)
		world.Quest.SetCurrentStageID(self, 720) -- ceiling collapses stop at 720
		world.MusicType.Remove(q.MUSCombat)
		world.VisualEffect.Play(self.DLC1SnowElfTelekinesisHandLEffect, world.ReferenceAlias.GetReference(self.Alias_Prince))
		rt.call(self.Alias_Prince, "TryToEvaluatePackage")
		world.Scene.Start(q.DLC1_BF_DunTempleQSTScene03)
		self.f21 = F21.Charging
		self.f21_t = 2.0
	end

	local function f21_tick(self)
		local q = quest(self)
		local prince = world.ReferenceAlias.GetReference(self.Alias_Prince)
		if self.f21 == F21.Charging and self.f21_t <= 0 then
			world.Sound.Play(q.FXRumbleFalmerBoss2D, prince)
			world.VisualEffect.Play(self.DLC01_SunAuraCloakEffect, prince)
			if prince then
				world.Actor.SetSubGraphFloatVariable(prince, "ftoggleBlend", 1.0)
				world.Actor.PlayIdle(prince, q.idleRitualSpellStart)
			end
			world.Game.ShakeController(0.3, 0.3, 8)
			world.Game.ShakeCamera(player(), 0.3, 8)
			world.ImageSpaceModifier.ApplyCrossFade(q.RitualCharge, 8)
			world.Game.DisablePlayerControls(false, true, true, false, true, true)
			world.Scene.Start(q.DLC1_BF_DunTempleQSTSCENEShiftBack)
			local ref = world.ReferenceAlias.GetReference(self.Alias_TempFinale2)
			if ref then world.ObjectReference.PlayAnimation(ref, "Stage2") end
			ref = world.ReferenceAlias.GetReference(self.Alias_TempFinale)
			if ref then world.ObjectReference.PlayAnimation(ref, "Stage2") end
			self.f21 = F21.Ritual
		elseif self.f21 == F21.Ritual then
			local finale = world.ReferenceAlias.GetReference(self.Alias_TempFinale)
			if finale and world.ObjectReference.IsAnimRunning(finale, "Stage2") then return end
			local trig = rt.cast(world.ReferenceAlias.GetReference(self.Alias_ZombieDragonNoFlyTrig), "DLC1DurnehviirNoFlyingTrigSCRIPT")
			if trig then
				local dragon = rt.cast(trig.triggerDragonRef, "Actor")
				if dragon then world.Actor.SetAllowFlying(dragon, true) end
				world.GlobalVariable.SetValue(trig.DLC1DurnehviirDisallowFlying, 0)
			end
			rt.call(self.Alias_ZombieDragonNoFlyTrig, "TryToDisableNoWait")
			world.FormList.RemoveAddedForm(q.SunDamageExceptionWorldSpaces, q.DLC01FalmerValley)
			rt.call(self.Alias_VisBlockers, "TryToDisable")
			local actor = world.ReferenceAlias.GetReference(self.Alias_Prince)
			if actor then world.Actor.SetGhost(actor, true) end
			actor = world.ReferenceAlias.GetReference(self.Alias_Serana)
			if actor then world.Actor.SetGhost(actor, true) end
			if prince then world.Actor.PlayIdle(prince, q.idleRitualSpellRelease) end
			world.Scene.Start(q.DLC1_BF_DunTempleQSTSceneKnockdown)
			rt.call(self.Alias_BossIceSpikes, "TryToDisableNoWait")
			world.Game.ShakeController(0.7, 0.7, 4)
			world.Game.ShakeCamera(player(), 1, 4)
			if prince then world.ObjectReference.KnockAreaEffect(prince, 1, 3000) end
			world.VisualEffect.Stop(self.DLC01_SunAuraCloakEffect, prince)
			if prince then world.Actor.SetSubGraphFloatVariable(prince, "ftoggleBlend", 0.0) end
			rt.call(self.Alias_BossFightLights, "TryToDisableNoWait")
			world.ImageSpaceModifier.ApplyCrossFade(q.FullWhite, 0.5)
			self.f21 = F21.WhiteOut
			self.f21_t = 0.5
		elseif self.f21 == F21.WhiteOut and self.f21_t <= 0 then
			self.f21 = F21.Idle
			world.ObjectReference.MoveTo(player(), world.ReferenceAlias.GetReference(self.Alias_PlayerKnockdownMarker))
			world.Game.DisablePlayerControls(true, true, true, true, true, true)
			world.Game.EnableFastTravel(false)
			world.ImageSpaceModifier.RemoveCrossFade(3.0)
			rt.call(self.Alias_Serana, "TryToMoveTo", world.ReferenceAlias.GetReference(self.Alias_SeranaKnockdownMarker))
			world.Game.ForceFirstPerson()
			world.Actor.PlayIdle(player(), q.TG05_KnockOut)
			local ref = rt.cast(world.ReferenceAlias.GetReference(self.Alias_DebrisController), "DLC1_BF_FallingDebrisControllerSCRIPT")
			if ref then rt.call(ref, "TryToDisableLightBeams") end
			world.Weather.ReleaseOverride()
			world.Quest.SetCurrentStageID(self, 800)
		end
	end

	function C:Fragment_32()
		if self.f32 ~= F32.Idle then return end
		self.f32_wave = world.ReferenceAlias.GetReference(self.Alias_WaveMarker03b)
		if self.f32_wave then rt.call(self.f32_wave, "CountDead") end
		self.f32 = F32.Counting
		self:OnTick()
	end

	local function f32_tick(self)
		if self.f32 == F32.Counting then
			if self.f32_wave and rt.cast(self.f32_wave, "DLC1_BF_WaveControllerSCRIPT").counting.name ~= "Idle" then return end
			local a = boss_alias(self)
			self.f32_boss = a and world.ReferenceAlias.GetReference(a) or nil
			if not self.f32_boss then
				self.f32 = F32.Idle
				return
			end
			rt.call(self.f32_boss, "Banish")
			self.f32 = F32.Banishing
			self.f32_t = 0.5
		elseif self.f32 == F32.Banishing and self.f32_t <= 0 then
			self.f32 = F32.Idle
			world.ObjectReference.DisableNoWait(self.f32_boss)
		end
	end

	function C:OnTick()
		split_tick(self)
		f20_tick(self)
		f21_tick(self)
		f32_tick(self)
	end
end
