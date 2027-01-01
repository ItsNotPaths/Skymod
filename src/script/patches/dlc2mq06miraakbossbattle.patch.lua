-- pex: teleportaway 02bd4ae9 7f1ac8b0
-- pex: teleportmiraak 5b40800c 94ea8de3
-- TeleportAway's dragon-kill branch polled DragonToKill.IsFlying()/IsDead() every 1 s before going
-- on; its off-cliff branch waited 0.2 s. TeleportMiraak itself waited 0.1 s before moving Miraak.
-- Now OnTick carries both: a poll phase for the dragon wait, and TeleportMiraak's own timer, with
-- an extra tail flag for the off-cliff branch's continuation (recovery scene, busy clear) that in
-- Papyrus only ran once TeleportMiraak's own wait had returned.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Away = rt.sequence("Idle", "PollDragon", "OffCliffWait")
	C.__vars.awayPhase = C.Away.Idle
	C.__vars.awayT = rt.timer(0.0)
	C.__vars.tmT = rt.timer(0.0)
	C.__vars.tmPending = rt.bool(false)
	C.__vars.tmTarget = rt.form("ObjectReference")
	C.__vars.tmOffCliffTail = rt.bool(false)

	function C:TeleportMiraak(teleportTarget)
		world.ObjectReference.PlaceAtMe(teleportTarget, self.DLC2MiraakBackExplosion)
		self.tmTarget = teleportTarget
		self.tmPending = true
		self.tmT = 0.1 -- fresh wait: TeleportMiraak can be called directly, not only from here
	end

	function C:TeleportAway()
		self.teleportBusy = true
		if self.SelfActor then
			world.ObjectReference.PlaceAtMe(self.SelfActor, self.DLC2MiraakAwayExplosion)
			world.ObjectReference.MoveTo(self.SelfActor, self.DLC2MQ06MiraakSaferoom)
		end
		if self.runningMiraakDeathEvent then
			if self.SelfActor then
				world.Actor.EquipItem(self.SelfActor, self.DLC2MiraakSkeleton)
				world.Actor.RemoveSpell(self.SelfActor, self.DLC2MiraakEtherealFXSpell)
			end
			world.VisualEffect.Stop(self.DLC2MiraakStreakE, self.SelfActor)
			if self.SelfActor then world.ObjectReference.MoveTo(self.SelfActor, self.MQ06MiraakDeathMarker) end
			world.Quest.SetCurrentStageID(self.DLC2MQ06, 500)
			self.teleportBusy = false
		elseif self.runningDragonKillEvent then
			self.awayPhase = C.Away.PollDragon
			self:OnTick()
		elseif self.teleportFromOffCliff then
			self.teleportFromOffCliff = false
			self.awayPhase = C.Away.OffCliffWait
			self.awayT = 0.2 -- fresh wait: TeleportAway is an external entry point
		end
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if self.awayPhase == C.Away.PollDragon then
			if self.awayT > 0 then return end
			local dragon = self.DragonToKill
			if dragon and world.Actor.IsFlying(dragon) and not world.Actor.IsDead(dragon) then
				self.awayT = self.awayT + 1.0
				return
			end
			self.awayPhase = C.Away.Idle
			local actor = world.ReferenceAlias.GetReference(self)
			if actor then world.Actor.AddSpell(actor, self.DLC2MiraakFakeShoutSpell) end
			self.waitingForDragonKillSceneToEnd = true
			world.Scene.Start(self.DLC2MQ06MiraakKillDragonScene)
			self:TeleportMiraak(self.DLC2MiraakFightTeleportMarkerMid)
		elseif self.awayPhase == C.Away.OffCliffWait then
			if self.awayT > 0 then return end
			self.awayPhase = C.Away.Idle
			self.tmOffCliffTail = true
			self:TeleportMiraak(self.DLC2MQ06FightFallTeleportMarker)
		end
		if self.tmPending and self.tmT <= 0 then
			self.tmPending = false
			local miraak = self.SelfActor
			if miraak then
				world.ObjectReference.MoveTo(miraak, self.tmTarget)
				if not world.Actor.IsDead(miraak) then world.Actor.PlaySubGraphAnimation(miraak, "SkinFadeIn") end
			end
			self.teleportBusy = false
			if self.tmOffCliffTail then
				self.tmOffCliffTail = false
				if not (miraak and world.Actor.IsDead(miraak)) then
					world.Scene.Start(self.DLC2MQ06MiraakFallRecoveryScene)
				end
				self.teleportBusy = false
			end
		end
	end
end
