-- pex: advancecampaignphase 891f22e2
-- pex: callsetownerforpurchasedlocations d7952737
-- pex: playerjoinsactivecampaign d86f0bbb
-- pex: stoptutorialmission 8ab8a2f3
-- AdvanceCampaignPhase polled every 10 s until the player left the faction leader's town;
-- stopTutorialMission waited for CWMission00 to stop. Now `advancing` has a 10 s timer, and the
-- CWMission00 wait is CWScript.finishCampaign's. Callers read IsAdvancing().
-- CallSetOwnerForPurchasedLocations: no change, setOwner returns at once.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.advancing = rt.bool(false) -- a default advance waits for the player to leave
	C.__vars.advanceT = rt.timer(0.0)
	C.__vars.tutorialOwed = rt.bool(false) -- the player joined; the tutorial starts once missions settle
	C.__vars.TickRate = rt.float(1.0)
	local Waiting = rt.state(C, "Waiting")

	local function player_near_leader(self)
		local leader = self.CWs and world.ReferenceAlias.GetReference(rt.get(self.CWs, "AliasFactionLeader"))
		local at = leader and world.ObjectReference.GetCurrentLocation(leader)
		local player = world.Game.GetPlayer()
		return at and rt.call(at, "IsSameLocation", world.ObjectReference.GetCurrentLocation(player), self.LocTypeHabitation)
	end

	local function finishing(self) return self.CWs ~= nil and self.CWs.finishingCampaign end

	local function advance(self, phaseToSetTo)
		local phase = self.CWCampaignPhase
		if phaseToSetTo > 0 then
			world.GlobalVariable.SetValue(phase, phaseToSetTo)
		else
			world.GlobalVariable.SetValue(phase, world.GlobalVariable.GetValue(phase) + 1)
		end
		local debugStart = self.CWs and rt.get(self.CWs, "debugStartingCampaignPhase") or 0
		if debugStart ~= 0 and world.GlobalVariable.GetValue(phase) < debugStart then world.GlobalVariable.SetValue(phase, debugStart) end
		local debugOn = world.GlobalVariable.GetValue(self.DebugOn) == 1
		if debugOn then world.Debug.Notification(rt.concat("CWCampaignPhase: ", world.GlobalVariable.GetValue(phase))) end
		self.NextPhaseDay = world.GlobalVariable.GetValue(self.GameDaysPassed) + self.AcceptDays
		self.Mission1Type, self.Mission2Type, self.Mission3Type = 0, 0, 0
		self.AcceptedHooks, self.AcceptedMission = 0, 0
		self:SetCurrentAttackDelta()
		self:StartMissions()
		if debugOn then world.Debug.MessageBox("CWCampaignScript: Ready to start campaign.") end
	end

	-- True while an advance waits, or while the missions it started are resolving off screen.
	function C:IsAdvancing()
		return self.advancing or finishing(self)
	end

	rt.params(C, "AdvanceCampaignPhase", { { "OptionalPhaseToSetTo", -1 } })
	function C:AdvanceCampaignPhase(OptionalPhaseToSetTo)
		if world.GlobalVariable.GetValue(self.CWCampaignPhase) ~= 0 and OptionalPhaseToSetTo == -1 then
			if self.advancing then return end -- a run happens once
			if player_near_leader(self) then
				self.advancing = true
				self.advanceT = 10.0
				self:GotoState("Waiting")
				return
			end
		end
		advance(self, OptionalPhaseToSetTo)
	end

	function C:PlayerJoinsActiveCampaign()
		if self.tutorialOwed then return end
		self:ForceFieldHQAliases()
		self:SetCWCampaignFieldCOAliases()
		self:UpdateCWCampaignObjAliases()
		self:AdvanceCampaignPhase(1)
		self.tutorialOwed = true
		self:GotoState("Waiting")
		self:OnTick()
	end

	function C:stopTutorialMission()
		if self.CWMission00 then world.Quest.Stop(self.CWMission00) end
	end

	function Waiting:OnTick()
		if self.advancing and self.advanceT <= 0 then
			if player_near_leader(self) then
				self.advanceT = self.advanceT + 10.0
			else
				self.advancing = false
				advance(self, -1)
			end
		end
		if self.tutorialOwed and not finishing(self) then
			self.tutorialOwed = false
			self:startTutorialMission()
		end
		if not self.advancing and not self.tutorialOwed then self:GotoState("") end
	end
end
