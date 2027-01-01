-- pex: fragment_0 e0051d26
-- pex: fragment_4 ec1e73d9
-- pex: fragment_12 27abc31e
-- pex: fragment_20 db80fb65
-- Stage 0 polled for DoneSettingUpAliases; shutdown (12) polled every 5 s until the player left
-- the fort, then blocked in WinHoldAndSetOwner or SetNewOwnerOfFort (setOwner); success (20)
-- stopped the quest after WinHoldOffScreenIfNotDoingCapitalBattles. Each now waits on that fact.
-- Fragment_4: no change, only a log line followed StartCWCitizensFlee.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Shutdown = rt.sequence("Idle", "AwaitPlayerGone", "AwaitGarrisons")
	local D = C.Shutdown
	local v = C.__vars
	v.aliasesOwed = rt.bool(false) -- stage 0 waits for SetUpAliases
	v.shutdown = D.Idle
	v.stopOwed = rt.bool(false)    -- stage 9000 stops the quest once the hold's resets end
	v.TickRate = rt.float(0.1)
	local Waiting = rt.state(C, "Waiting")

	local function kmy(self) return rt.cast(self, "CWFortSiegeScript") end
	local function mission(self) return rt.cast(self, "CWFortSiegeMissionScript") end
	local function resetting(self) return kmy(self).CWs.resettingGarrisons end

	-- The aliases named prefix1..prefixN, in order, then nil up to `slots`.
	local function aliases(self, prefix, n, slots)
		local t = {}
		for i = 1, slots or n do t[i] = i <= n and self[prefix .. i] or nil end
		return table.unpack(t, 1, slots or n)
	end

	local function each(self, prefix, n, fn, ...)
		for i = 1, n do
			local alias = self[prefix .. i]
			if alias then rt.call(alias, fn, ...) end
		end
	end

	local function register_reinforcements(self)
		local q, m, fort = kmy(self), mission(self), world.LocationAlias.GetLocation(self.Alias_Fort)
		rt.call(q, "RegisterAliasesWithCWReinforcementScript", fort)
		rt.call(q, "RegisterSpawnAttackerAliasesWithCWReinforcementScript", self.Alias_RespawnAttackerPhase1A, self.Alias_RespawnAttackerPhase1B,
			self.Alias_RespawnAttackerPhase1C, self.Alias_RespawnAttackerPhase1D, self.Alias_RespawnAttackerPhase1FailSafe)
		rt.call(q, "RegisterSpawnDefenderAliasesWithCWReinforcementScript", self.Alias_RespawnDefenderPhase1A, self.Alias_RespawnDefenderPhase1B,
			self.Alias_RespawnDefenderPhase1C, self.Alias_RespawnDefenderPhase1D, self.Alias_RespawnDefenderPhase1FailSafe)
		if m.SpecialNonFortSiege == 0 and m.SpecialCapitalResolutionFortSiege == 0 then
			local attacking = rt.call(q.CWs, "IsPlayerAttacking", fort)
			rt.call(q, "SetPoolAttackerOnCWReinforcementScript", 20, 1.0, 1.0, attacking)
			rt.call(q, "SetPoolDefenderOnCWReinforcementScript", 20, 1.0, 1.0, not attacking)
		else
			rt.call(q, "SetInfinitePoolsOnCWReinforcementScript")
		end
		rt.call(q, "DisableAllAliases")
		rt.call(q, "RegisterInteriorSpawnerAliases", aliases(self, "Alias_InteriorSpawner", 16))
		rt.call(q, "RegisterInteriorDefenderAliases", aliases(self, "Alias_InteriorDefender", 16))
		rt.call(q, "CreateInteriorDefenders", fort)
		rt.call(q, "DisableInteriorDefenders")
		if m.SpecialNonFortSiege == 1 then -- the final attack inside Solitude or Windhelm: accept at once
			rt.call(q.CWs, "StartCWCitizensFlee", fort)
			world.Quest.SetCurrentStageID(self, 10)
			rt.call(self.Alias_CWFortSiegeClutterToggle, "TryToEnable")
			rt.call(self.Alias_CWFortSiegeClutterEnableForever, "TryToEnable")
			rt.call(self.Alias_CWFortSiegeClutterDisableForever, "TryToDisable")
		end
	end

	function C:Fragment_0()
		if self.aliasesOwed then return end
		local q, m = kmy(self), mission(self)
		if m.SpecialNonFortSiege == 0 and m.SpecialCapitalResolutionFortSiege == 0 then
			rt.call(m, "FlagFieldCOWithPotentialMissionFactions", 99, false, 0)
			rt.call(m, "ResetCommonMissionProperties")
		elseif m.SpecialCapitalResolutionFortSiege == 1 then
			rt.call(m, "ResetCommonMissionProperties")
		end
		rt.call(q, "RegisterImperialAttackerAliases", aliases(self, "Alias_AttackerImperial", 10))
		rt.call(q, "RegisterSonsAttackerAliases", aliases(self, "Alias_AttackerSons", 10))
		rt.call(q, "RegisterImperialDefenderAliases", aliases(self, "Alias_DefenderImperial", 10))
		rt.call(q, "RegisterSonsDefenderAliases", aliases(self, "Alias_DefenderSons", 10))
		rt.call(q, "RegisterAttackerAliases", aliases(self, "Alias_Attacker", 10))
		rt.call(q, "RegisterDefenderAliases", aliases(self, "Alias_Defender", 10))
		rt.call(q, "RegisterGenericAliases", aliases(self, "Alias_BarricadeNormal", 16, 30))
		self.aliasesOwed = true
		self:GotoState("Waiting")
		rt.call(q, "SetUpAliases", world.LocationAlias.GetLocation(self.Alias_Fort))
		self:OnTick()
	end

	local function aliases_tick(self)
		if not self.aliasesOwed or not kmy(self).DoneSettingUpAliases then return end
		self.aliasesOwed = false
		register_reinforcements(self)
	end

	function C:Fragment_12()
		if self.shutdown ~= D.Idle then return end
		local q, m = kmy(self), mission(self)
		if m.SpecialNonFortSiege == 0 and m.SpecialCapitalResolutionFortSiege == 0 then
			rt.call(m, "ProcessFieldCOFactionsOnQuestShutDown")
		end
		world.GlobalVariable.SetValue(q.CWBattlePhase, 0)
		rt.call(rt.get(q.CWs, "CWThreatCombatBarksS"), "RegisterBattlePhaseChanged")
		rt.call(self.Alias_MapMarker, "TryToEnable")
		self.shutdown = D.AwaitPlayerGone
		self:GotoState("Waiting")
		self:OnTick()
	end

	-- Shutdown once the player left the fort, up to the owner change.
	local function hand_over(self)
		local q, m, cws = kmy(self), mission(self), kmy(self).CWs
		local door = world.ReferenceAlias.GetReference(self.Alias_JarlsHouseDoor)
		if door then world.ObjectReference.BlockActivation(door, false) end
		rt.call(cws, "UnregisterEventHappening", world.LocationAlias.GetLocation(self.Alias_Fort))
		local enemies = rt.call(cws, "GetPlayerAllegianceEnemyFaction", true)
		rt.call(self.Alias_Jarl, "TryToRemoveFromFaction", enemies)
		rt.call(self.Alias_Housecarl, "TryToRemoveFromFaction", enemies)
		rt.call(rt.cast(self.Alias_Jarl, "DefaultAliasModAggression"), "ResetAggression")
		rt.call(rt.cast(self.Alias_HouseCarl, "DefaultAliasModAggression"), "ResetAggression")
		rt.call(q, "DisableAllAliases")
		rt.call(q, "DisableInteriorDefenders")
		rt.call(q, "DisableBarricades")
		self.shutdown = D.AwaitGarrisons
		if m.SpecialNonFortSiege == 1 or m.SpecialCapitalResolutionFortSiege == 1 then
			rt.call(cws, "StopCWCitizensFlee")
			rt.call(self.Alias_CWFortSiegeClutterToggle, "TryToDisable")
			if m.SpecialCapitalResolutionFortSiege == 1 then
				rt.call(cws, "WinHoldAndSetOwner", world.LocationAlias.GetLocation(self.Alias_Hold), true, false) -- assumes the attackers won
			end
		else
			rt.call(q, "SetNewOwnerOfFort", 1000, 2000)
		end
	end

	-- The rest of the shutdown, once the owner change is done.
	local function clean_up(self)
		local allies = rt.get(kmy(self).CWs, "CWSurrenderTemporaryAllies")
		world.Actor.RemoveFromFaction(world.Game.GetPlayer(), allies)
		rt.call(self.Alias_Jarl, "TryToRemoveFromFaction", allies)
		rt.call(self.Alias_HouseCarl, "TryToRemoveFromFaction", allies)
		each(self, "Alias_Attacker", 10, "TryToRemoveFromFaction", allies)
		each(self, "Alias_Defender", 10, "TryToRemoveFromFaction", allies)
		each(self, "Alias_BarricadeNormal", 16, "TryToDisable") -- the final sieges keep them off too
		rt.call(mission(self), "ToggleOnComplexWIInteractions", self.Alias_Fort)
		rt.call(kmy(self), "DeleteWhenAbleInteriorDefenders") -- last
	end

	local function shutdown_tick(self)
		if self.shutdown == D.AwaitPlayerGone then
			if rt.call(world.Game.GetPlayer(), "IsInLocation", world.LocationAlias.GetLocation(self.Alias_Fort)) then return end
			hand_over(self)
		end
		if self.shutdown == D.AwaitGarrisons and not resetting(self) then
			self.shutdown = D.Idle
			clean_up(self)
		end
	end

	function C:Fragment_20()
		if self.stopOwed then return end
		local m, cws = mission(self), kmy(self).CWs
		self.stopOwed = true
		self:GotoState("Waiting")
		if m.SpecialNonFortSiege == 0 and m.SpecialCapitalResolutionFortSiege == 0 then
			rt.call(m, "FlagFieldCOWithMissionResultFaction", 99, false)
			local hold = world.LocationAlias.GetLocation(self.Alias_Hold)
			rt.call(cws, "registerMissionSuccess", hold, true)
			rt.call(cws, "AddCivilWarAchievment", 2, world.LocationAlias.GetLocation(self.Alias_Fort))
			rt.call(cws, "WinHoldOffScreenIfNotDoingCapitalBattles", hold, true, false)
		end
		self:OnTick()
	end

	local function stop_tick(self)
		if not self.stopOwed or resetting(self) then return end
		self.stopOwed = false
		world.Quest.Stop(self)
	end

	function Waiting:OnTick()
		aliases_tick(self)
		shutdown_tick(self)
		stop_tick(self)
		if not self.aliasesOwed and self.shutdown == D.Idle and not self.stopOwed then self:GotoState("") end
	end
end
