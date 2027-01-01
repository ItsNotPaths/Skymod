-- pex: turnback 5e704e4a
-- TurnBack polled bIsSynced every 0.1s, then ran one-shot steps split by a flat Wait(FadeSeconds).
-- __turningBack still guards the one-shot entry; a WaitSync/Fading stage plus one timer replaces
-- the poll and the flat wait.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.TurnStage = rt.sequence("Idle", "WaitSync", "Fading")
	C.__vars.turnStage = C.TurnStage.Idle
	C.__vars.turnT = rt.timer(0.0)
	local S = C.TurnStage
	local converted_tick = C.__fn.ontick -- StartRampage's own split tick

	function C:TurnBack()
		if self.__turningBack then return end
		self.__turningBack = true
		world.Form.UnregisterForUpdateGameTime(self)
		self.turnStage = S.WaitSync
		self:OnTick() -- the poll's first check is at once
	end

	function C:OnTick()
		converted_tick(self)
		if self.turnStage == S.Idle then return end
		if self.turnStage == S.WaitSync then
			local player = world.Game.GetPlayer()
			if world.ObjectReference.GetAnimationVariableBool(player, "bIsSynced") then return end
			world.Actor.SetGhost(player, true)
			world.VisualEffect.Stop(self.FeedBloodVFX, player)
			world.ImageSpaceModifier.Apply(self.WerewolfChange, 1.0)
			world.ImageSpaceModifier.Apply(self.FadeToBlack, 1.0)
			self.turnStage, self.turnT = S.Fading, self.FadeSeconds
			return
		end
		if self.turnT > 0 then return end
		world.ImageSpaceModifier.PopTo(self.FadeToBlack, self.HoldBlack, 1.0)
		world.Game.SetBeastForm(false)
		world.Game.EnablePlayerControls(false, false, true, false, false, false, false, false, 1)
		world.Game.ShowFirstPersonGeometry(true)
		local player = world.Game.GetPlayer()
		world.Actor.UnequipShout(player, self.CurrentHowl)
		world.Actor.RemoveShout(player, self.CurrentHowl)
		world.Actor.SetAttackActorOnSight(player, false)
		world.Actor.RemoveFromFaction(player, self.PlayerWerewolfFaction)
		world.Actor.RemoveFromFaction(player, self.WerewolfFaction)
		for i = 0, world.FormList.GetSize(self.CrimeFactions) - 1 do
			local ref = rt.cast(world.FormList.GetAt(self.CrimeFactions, i), "faction")
			if ref then world.Faction.SetPlayerEnemy(ref, false) end
		end
		world.Game.SetPlayerReportCrime(true)
		world.Game.EnableFastTravel(true)
		world.Actor.ResetHealthAndLimbs(player)
		world.MusicType.Remove(self.CombatMusic)
		world.Scene.Start(self.PostRampageScene)
		self.turnStage = S.Idle
	end
end
