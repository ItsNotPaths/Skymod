-- pex: quickstartsiege 48daf681
-- QuickStartSiege polled once a second for CWScript's Init, blocked in setOwner, polled for the
-- siege quest, and for a finale also polled CWSiege, CWFortSiege and CWFinale stages. Now `quick`
-- steps through those waits; the siege being set up is kept as facts (qs*).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Quick = rt.sequence("Idle", "AwaitInit", "AwaitGarrisons", "AwaitSiege", "AwaitFinale", "AwaitFinaleStage")
	local Q = C.Quick
	local v = C.__vars
	v.quick = Q.Idle
	v.qsHold, v.qsAttacker, v.qsAllegiance, v.qsDebugOn = rt.int(0), rt.int(0), rt.int(0), rt.int(1)
	v.qsMinorHold, v.qsFinale = rt.bool(false), rt.bool(false)
	v.qsFieldCO = rt.form("ObjectReference")
	v.TickRate = rt.float(1.0)
	local QuickStarting = rt.state(C, "QuickStarting")

	function C:QuickStartSiege(Hold, Attacker, PlayerAllegiance, CWDebugOn, IsMinorHold, QuickStartFinale)
		if self.quick ~= Q.Idle then return end
		self.qsHold, self.qsAttacker, self.qsAllegiance, self.qsDebugOn = Hold, Attacker, PlayerAllegiance, CWDebugOn
		self.qsMinorHold, self.qsFinale = IsMinorHold, QuickStartFinale
		self.quick = Q.AwaitInit
		self:GotoState("QuickStarting")
		self:OnTick()
	end

	-- CW started on the player's side; a hold the attacker owns goes back to the defender (true).
	local function start_war(self)
		local cws, attacker = self.CWs, self.qsAttacker
		world.GlobalVariable.SetValue(rt.get(cws, "debugOn"), self.qsDebugOn)
		world.Quest.Stop(rt.get(cws, "CW00A"))
		world.Quest.Stop(rt.get(cws, "CW00B"))
		world.Quest.Stop(rt.get(cws, "CW01A"))
		world.Quest.Stop(rt.get(cws, "CW01B"))
		rt.call(rt.get(cws, "CWAlliesS"), "MakeHadvarAndRalofPotentialAllies")
		world.Quest.SetCurrentStageID(cws, self.qsAllegiance)
		local hold = rt.call(cws, "getLocationForHold", self.qsHold)
		if world.Location.GetKeywordData(hold, rt.get(cws, "CWOwner")) ~= attacker then return false end
		local defender = rt.call(cws, "GetOppositeFactionInt", attacker)
		world.Location.SetKeywordData(hold, rt.get(cws, "CWOwner"), defender)
		rt.call(cws, "SetOwner", rt.call(cws, "GetCapitalLocationForHold", hold), defender)
		rt.call(cws, "SetOwner", rt.call(cws, "GetCampLocationForHold", hold, attacker), attacker)
		return true
	end

	local function start_siege(self)
		local cws = self.CWs
		local hold = rt.call(cws, "getLocationForHold", self.qsHold)
		if self.qsHold == 4 then
			world.Quest.SetCurrentStageID(rt.get(cws, "CW03"), 100)
			world.Quest.Stop(rt.get(cws, "CW03"))
		end
		if self.qsAttacker == self.qsAllegiance then
			self.qsFieldCO = rt.call(cws, "GetReferenceCampFieldCOForHold", hold, self.qsAllegiance)
		else
			self.qsFieldCO = rt.call(cws, "GetReferenceHQFieldCOForHold", hold, self.qsAllegiance)
		end
		self.quick = Q.AwaitSiege
		rt.call(cws, "CreateMissions", hold, self.qsFieldCO, true, self.qsFieldCO)
	end

	local function siege_running(self)
		if self.qsMinorHold then return world.Quest.IsRunning(self.CWFortSiege) end
		return world.Quest.IsRunning(self.CWSiege)
	end

	local function join_siege(self)
		local cws = self.CWs
		self.quick = self.qsFinale and Q.AwaitFinale or Q.Idle
		world.ObjectReference.MoveTo(world.Game.GetPlayer(), self.qsFieldCO)
		if not world.Quest.IsStageDone(cws, 50) then
			world.Quest.SetCurrentStageID(cws, 50)
			world.Quest.SetCurrentStageID(rt.get(cws, "CW03"), 210)
			world.Quest.SetCurrentStageID(rt.get(cws, "CWSiegeS"), 1)
		end
	end

	function QuickStarting:OnTick()
		if self.quick == Q.AwaitInit then
			if rt.get(self.CWs, "Init") == 0 then return end
			self.quick = Q.AwaitGarrisons
			if not start_war(self) then start_siege(self) end
		end
		if self.quick == Q.AwaitGarrisons then
			if self.CWs.resettingGarrisons then return end
			start_siege(self)
		end
		if self.quick == Q.AwaitSiege then
			if not siege_running(self) then return end
			join_siege(self)
		end
		if self.quick == Q.AwaitFinale then
			if not (world.Quest.IsStageDone(self.CWSiege, 1) and world.Quest.IsStageDone(self.CWFortSiege, 10) and world.Quest.IsRunning(self.CWFinale)) then return end
			self.quick = Q.AwaitFinaleStage
			world.Quest.SetCurrentStageID(self.CWFinale, 10)
		end
		if self.quick == Q.AwaitFinaleStage then
			if not world.Quest.IsStageDone(self.CWFinale, 10) then return end
			self.quick = Q.Idle
			world.ObjectReference.MoveTo(world.Game.GetPlayer(), world.ReferenceAlias.GetReference(self.CWFinaleLeaderAlias))
		end
		if self.quick == Q.Idle then self:GotoState("") end
	end
end
