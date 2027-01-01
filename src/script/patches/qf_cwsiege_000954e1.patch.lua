-- pex: fragment_5 0b2896fa 968e584e
-- pex: fragment_25 83742300 7c067929
-- Fragment_5 sets up one city's siege: wait for DoneTurningOnAliases, dispatch per city (Solitude
-- and Windhelm-attack call SetupInteriorSiege and must wait for it), then a shared tail that
-- waits for CWPrepareCity on defense. Three waits become three stages of one field, driven from
-- the class's existing OnTick (S6 split), called first. Fragment_25 needs no change: its own
-- waits are inside FailAttackQuest/SucceedDefenseQuest, both free tails (not in this batch).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.F5 = rt.sequence("Idle", "WaitAliases", "WaitSetup", "WaitPrepareCity")
	C.__vars.f5stage = C.F5.Idle
	local S = C.F5

	local function kmyQuest(self) return rt.cast(self, "cwsiegescript") end

	-- Camp, reinforcements, catapults, barricade, then per-city dispatch. Returns true if it
	-- started SetupInteriorSiege (caller must then wait for it in WaitSetup).
	local function afterAliases(self, q)
		rt.call(rt.get(q.CWs, "CWAlliesS"), "EnableActiveAllies")
		if rt.call(q.CWs, "ImperialsAreAttacking", world.LocationAlias.GetLocation(self.Alias_City)) then
			rt.call(self.Alias_CampEnableMarkerImperial, "TryToEnable")
		else
			rt.call(self.Alias_CampEnableMarkerSons, "TryToEnable")
		end
		local attacker = rt.call(q.CWs, "GetAttacker", world.LocationAlias.GetLocation(self.Alias_City))
		if attacker == rt.get(q.CWs, "iImperials") then
			rt.call(self.Alias_AttackerImperialReinforceEnabler, "TryToEnable")
		elseif attacker == rt.get(q.CWs, "iSons") then
			rt.call(self.Alias_AttackerSonsReinforceEnabler, "TryToEnable")
		end
		rt.call(self.Alias_BattleCenterMarker, "TryToEnable")

		local crc = rt.cast(rt.cast(self, "quest"), "cwreinforcementcontrollerscript")
		if rt.call(q, "IsAttack") then
			crc.ShowAttackerPoolObjective = false
			crc.ShowDefenderPoolObjective = false
		else
			crc.ShowAttackerPoolObjective = true
			crc.ShowDefenderPoolObjective = false
		end

		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultAttacker1)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultAttacker2)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultAttacker3)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultAttacker4)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultDefender1)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultDefender2)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultDefender3)
		rt.call(q, "TryToTurnOnCatapultAlias", self.Alias_CatapultDefender4)
		local ref = world.ReferenceAlias.GetReference(self.Alias_MainGateExterior)
		if ref then world.ObjectReference.BlockActivation(ref, true) end
		rt.call(rt.cast(self.Alias_Barricade1A, "cwsiegebarricadescript"), "ClearGlobals")

		local city = world.LocationAlias.GetLocation(self.Alias_City)
		if city == rt.get(q.CWs, "WhiterunLocation") then
			world.GlobalVariable.SetValue(self.MQ106TurnOffRandomDragons, 1)
			rt.call(self.Alias_WhiterunBridgeLever1, "TryToEnable")
			rt.call(self.Alias_WhiterunBridgeLever2, "TryToEnable")
			if rt.call(q, "IsAttack") then
				rt.call(self.Alias_WhiterunIntEnableOnly, "TryToEnable")
				rt.call(self.Alias_WhiterunIntDisableOnly, "TryToDisable")
				world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
				world.Scene.Start(q.CWAttackerStartingScene)
				local actor = world.ReferenceAlias.GetReference(self.Alias_WhiterunSeverioPelagia)
				if actor then
					world.Actor.Kill(actor)
					world.ObjectReference.MoveToMyEditorLocation(actor)
				end
			else
				rt.call(self.Alias_DisableFastTravelTrigger, "TryToEnable")
				world.GlobalVariable.SetValue(q.CWBattlePhase, 1)
				rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
				rt.call(self.Alias_ThreatTriggersToggle, "TryToEnable")
				world.Scene.Start(q.CWSiegeDefenderStartingScene)
			end
			rt.call(self.Alias_WhiterunCaravanMarker, "TryToDisable")
			rt.call(self.Alias_WhiterunCaravanActor01, "TryToDisable")
			rt.call(self.Alias_WhiterunCaravanActor02, "TryToDisable")
			rt.call(self.Alias_WhiterunCaravanActor03, "TryToDisable")
			rt.call(self.Alias_WhiterunCaravanActor04, "TryToDisable")
			rt.call(self.Alias_WhiterunExtEnableOnly, "TryToEnable")
			rt.call(self.Alias_WhiterunExtDisableOnly, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker1, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker2, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker3, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker4, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker5, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker6, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker7, "TryToDisable")
			rt.call(self.Alias_WhiterunDisableNearbyGarrisonEnableMarker8, "TryToDisable")
			rt.call(rt.cast(q.DA08, "da08questscript"), "WhiterunSiegeHappening", true)
			return false
		elseif city == rt.get(q.CWs, "MarkarthLocation") then
			if rt.call(q, "IsAttack") then
				world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
				world.Scene.Start(q.CWAttackerStartingScene)
			else
				world.GlobalVariable.SetValue(q.CWBattlePhase, 1)
				rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
				rt.call(self.Alias_ThreatTriggersToggle, "TryToEnable")
			end
			rt.call(self.Alias_MarkarthDisableNearbyGarrisonEnableMarker1, "TryToDisable")
			rt.call(self.Alias_MarkarthDisableNearbyGarrisonEnableMarker2, "TryToDisable")
			rt.call(self.Alias_MarkarthDisableNearbyGarrisonEnableMarker3, "TryToDisable")
			rt.call(self.Alias_MarkarthDisableNearbyGarrisonEnableMarker4, "TryToDisable")
			return false
		elseif city == rt.get(q.CWs, "RiftenLocation") then
			if rt.call(q, "IsAttack") then
				world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
				world.Scene.Start(q.CWAttackerStartingScene)
			else
				world.GlobalVariable.SetValue(q.CWBattlePhase, 1)
				rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
				rt.call(self.Alias_ThreatTriggersToggle, "TryToEnable")
			end
			rt.call(self.Alias_RiftenDisableNearbyGarrisonEnableMarker1, "TryToDisable")
			rt.call(self.Alias_RiftenDisableNearbyGarrisonEnableMarker2, "TryToDisable")
			return false
		elseif city == rt.get(q.CWs, "SolitudeLocation") then
			if rt.call(q, "IsAttack") then
				world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
				world.Scene.Start(q.CWAttackerStartingScene)
				rt.call(self.Alias_Defender1General, "TryToDisable")
				rt.call(self.Alias_Defender2, "TryToDisable")
				rt.call(self.Alias_Defender3, "TryToDisable")
				rt.call(self.Alias_Defender4, "TryToDisable")
				rt.call(self.Alias_Defender5, "TryToDisable")
				rt.call(self.Alias_Defender6, "TryToDisable")
				rt.call(self.Alias_Defender7, "TryToDisable")
				rt.call(self.Alias_Defender8, "TryToDisable")
				rt.call(self.Alias_Defender9, "TryToDisable")
				rt.call(self.Alias_Defender10, "TryToDisable")
				world.Quest.SetCurrentStageID(q.SolitudeOpening, 200)
				rt.call(q, "SetupInteriorSiege", city, world.ReferenceAlias.GetReference(self.Alias_FieldCO), world.ReferenceAlias.GetReference(self.Alias_CityCenterMarker))
				return true
			end
			world.GlobalVariable.SetValue(q.CWBattlePhase, 1)
			rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
			rt.call(self.Alias_ThreatTriggersToggle, "TryToEnable")
			rt.call(self.Alias_SolitudeDisableNearbyGarrisonEnableMarker1, "TryToDisable")
			rt.call(self.Alias_SolitudeDisableNearbyGarrisonEnableMarker2, "TryToDisable")
			rt.call(self.Alias_SolitudeCaravanMarker, "TryToDisable")
			return false
		elseif city == rt.get(q.CWs, "WindhelmLocation") then
			if rt.call(q, "IsAttack") then
				world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
				world.Scene.Start(q.CWAttackerStartingScene)
				rt.call(q.MS11, "CivilWarBattle", true)
				rt.call(self.Alias_Defender1General, "TryToDisable")
				rt.call(self.Alias_Defender2, "TryToDisable")
				rt.call(self.Alias_Defender3, "TryToDisable")
				rt.call(self.Alias_Defender4, "TryToDisable")
				rt.call(self.Alias_Defender5, "TryToDisable")
				rt.call(self.Alias_Defender6, "TryToDisable")
				rt.call(self.Alias_Defender7, "TryToDisable")
				rt.call(self.Alias_Defender8, "TryToDisable")
				rt.call(self.Alias_Defender9, "TryToDisable")
				rt.call(self.Alias_Defender10, "TryToDisable")
				rt.call(q, "SetupInteriorSiege", city, world.ReferenceAlias.GetReference(self.Alias_FieldCO), world.ReferenceAlias.GetReference(self.Alias_CityCenterMarker))
				return true
			end
			world.GlobalVariable.SetValue(q.CWBattlePhase, 1)
			rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
			rt.call(self.Alias_ThreatTriggersToggle, "TryToEnable")
			rt.call(self.Alias_WindhelmCaravanMarker, "TryToDisable")
			local ref = world.ReferenceAlias.GetReference(self.Alias_WindhelmDockGate)
			if ref then
				world.ObjectReference.SetLockLevel(ref, 255)
				world.ObjectReference.Lock(ref)
			end
			return false
		end
		return false
	end

	-- The Solitude/Windhelm tail that only runs once SetupInteriorSiege has finished.
	local function afterSetup(self, q)
		local city = world.LocationAlias.GetLocation(self.Alias_City)
		if city == rt.get(q.CWs, "SolitudeLocation") then
			rt.call(self.Alias_SolitudeDisableNearbyGarrisonEnableMarker1, "TryToDisable")
			rt.call(self.Alias_SolitudeDisableNearbyGarrisonEnableMarker2, "TryToDisable")
			rt.call(self.Alias_SolitudeCaravanMarker, "TryToDisable")
		elseif city == rt.get(q.CWs, "WindhelmLocation") then
			rt.call(self.Alias_WindhelmCaravanMarker, "TryToDisable")
			local ref = world.ReferenceAlias.GetReference(self.Alias_WindhelmDockGate)
			if ref then
				world.ObjectReference.SetLockLevel(ref, 255)
				world.ObjectReference.Lock(ref)
			end
		end
	end

	-- Shared "if either attack or defense" tail, every city.
	local function tail(self, q)
		world.Form.RegisterForUpdate(self, 1)
		local ref = rt.cast(rt.cast(q, "quest"), "cwsiegepollplayerlocation")
		if ref then
			rt.call(ref, "RegisterBattleCenterMarkerAndLocation",
				world.ReferenceAlias.GetReference(self.Alias_BattleCenterMarker), world.LocationAlias.GetLocation(self.Alias_City))
		end
		if rt.call(q, "IsAttack") then
			world.Quest.SetObjectiveDisplayed(q.CWSiegeObj, 1000, 1)
		else
			world.Quest.SetObjectiveDisplayed(q.CWSiegeObj, 2000, 1)
		end
		rt.call(self.Alias_CatapultDefender1, "TryToDisable")
		rt.call(self.Alias_CatapultDefender2, "TryToDisable")
		rt.call(self.Alias_CatapultDefender3, "TryToDisable")
		rt.call(self.Alias_CatapultDefender4, "TryToDisable")
		if rt.call(q, "IsAttack") then
			rt.call(rt.cast(self.Alias_Attacker1General, "cwsiegegeneralscript"), "StartCheckingDistanceToPlayer")
		else
			rt.call(rt.cast(self.Alias_Defender1General, "cwsiegegeneralscript"), "StartCheckingDistanceToPlayer")
		end
	end

	local function finish(self, q)
		rt.call(q.CWs, "AddEnemyFortsToBackToWar", false)
		self.f5stage = S.Idle
	end

	-- After the tail: attack is done at once, defense waits for CWPrepareCity to start.
	local function afterTail(self, q)
		tail(self, q)
		if rt.call(q, "IsAttack") then
			finish(self, q)
		else
			self.f5stage = S.WaitPrepareCity
		end
	end

	function C:Fragment_5()
		if self.f5stage ~= S.Idle then return end -- a second start is dropped
		local q = kmyQuest(self)
		rt.call(self.Alias_WhiterunCompanionsTrigger01, "TryToDisable")
		rt.call(self.Alias_WhiterunCompanionsTrigger02, "TryToDisable")
		rt.call(q, "ToggleMapMarkersAndFastTravelStartBattle", rt.call(q, "IsAttack"))
		rt.call(self.Alias_GarrisonEnableMarkerImperialExterior, "TryToDisable")
		rt.call(self.Alias_GarrisonEnableMarkerSonsExterior, "TryToDisable")
		rt.call(q, "TurnOnAliases", rt.call(q, "IsAttack"))
		self.f5stage = S.WaitAliases
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		local q = kmyQuest(self)
		if self.f5stage == S.WaitAliases then
			if not q.DoneTurningOnAliases then return end
			if afterAliases(self, q) then
				self.f5stage = S.WaitSetup
			else
				afterTail(self, q)
			end
		elseif self.f5stage == S.WaitSetup then
			if q.siegeWaiting then return end
			afterSetup(self, q)
			afterTail(self, q)
		elseif self.f5stage == S.WaitPrepareCity then
			if not world.Quest.IsRunning(rt.get(q.CWs, "CWPrepareCity")) then return end
			world.Quest.SetCurrentStageID(rt.get(q.CWs, "CWPrepareCity"), 1)
			finish(self, q)
		end
	end
end
