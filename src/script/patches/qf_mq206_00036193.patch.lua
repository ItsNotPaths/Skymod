-- pex: fragment_25 4d0dceb3
-- Fragment_25 called kmyQuest.CleanUpTimeTravelEffects(), which blocked for 4s, then ran the rest
-- (enable/disable aliases, release the weather override again, move the player, start the present
-- day scene). CleanUpTimeTravelEffects is now start-and-return, so the rest waits for it to
-- settle (its "effects" field back to Idle) before running, in the same order as Papyrus.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.f25Pending = rt.bool(false)
	C.__vars.TickRate = rt.float(0.2)

	local function kmyQuest(self) return rt.cast(self.form, "mq206script") end

	local function finish(self)
		local q = kmyQuest(self)
		local player = world.Game.GetPlayer()
		world.Actor.SetGhost(player, false)
		world.Game.EnablePlayerControls()
		rt.call(self.Alias_StatePresent, "TryToEnable")
		rt.call(self.Alias_Paarthurnax, "TryToEnable")
		rt.call(self.Alias_StatePast, "TryToDisable")
		world.Game.ClearTempEffects()
		rt.call(self.Alias_Dragon1, "TryToDisable")
		rt.call(self.Alias_Felldir, "TryToDisable")
		rt.call(self.Alias_Hakon, "TryToDisable")
		rt.call(self.Alias_Gormlaith, "TryToDisable")
		rt.call(self.Alias_SceneAttackDragon1, "TryToDisable")
		rt.call(self.Alias_SceneAttackDragon2, "TryToDisable")
		rt.call(self.Alias_SceneAttackDragon3, "TryToDisable")
		world.Weather.ReleaseOverride()
		rt.call(self.DisableObjectTrigger, "DisableObjects", false)
		rt.call(self.DisableObjectTrigger, "ClearList")
		world.ObjectReference.MoveTo(player, world.ReferenceAlias.GetReference(self.Alias_TimeWound), 0.0, 0.0, 0.0, true)
		world.Game.SetInChargen(false, false, false)
		world.Quest.SetObjectiveCompleted(self, 20, true)
		world.Quest.SetObjectiveDisplayed(self, 30, true, false)
		local alduin = world.ReferenceAlias.GetReference(self.Alias_Alduin)
		if alduin then
			world.Actor.SetActorValue(alduin, "Aggression", 0)
			world.ObjectReference.Enable(alduin, false)
			world.Actor.SetForcedLandingMarker(alduin, world.ReferenceAlias.GetReference(self.Alias_AlduinLandingMarker))
		end
		local actor = world.ReferenceAlias.GetReference(self.Alias_Paarthurnax)
		if actor then world.Actor.SetForcedLandingMarker(actor, self.PaarthurnaxLandingMarker) end
		world.Faction.SetEnemy(self.AlduinFaction, self.PlayerFaction, false, false)
		world.Scene.Start(self.PresentDayScene)
		world.Game.RequestAutoSave()
		world.Quest.SetCurrentStageID(self.dunDragonMoundQST, 100)
	end

	function C:Fragment_25()
		rt.call(kmyQuest(self), "CleanUpTimeTravelEffects")
		self.f25Pending = true
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if not self.f25Pending then return end
		if kmyQuest(self).effects.name ~= "Idle" then return end
		self.f25Pending = false
		finish(self)
	end
end
