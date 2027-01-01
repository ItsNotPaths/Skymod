-- pex: ontriggerenter e56fae81 f0cf7d3f
-- OnTriggerEnter ran one of two blocks the first time the player entered the coffin: DB04 seals
-- the eavesdropper in, DB10 sends it into the lake. Each was a chain of one-shot steps; now a
-- sequence stage plus one stopwatch, in OnTick, continues from either block into the other.
local rt = require('skymod.rt')
local world = require('skymod.world')

local function trace(msg) world.Debug.Trace("coffin: " .. msg) end

return function(C)
	-- DB04: close the lid on the eavesdropper; DB10: the coffin falls into the lake
	C.Lid = rt.sequence("Idle", "Db04Close", "Db04Sealed", "Db10Close", "Db10Crash", "Db10Sleep", "Db10Wake",
		"Db10Flood", "Db10Lake", "Done")
	C.__vars.lid = C.Lid.Idle
	C.__vars.lidT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local L = C.Lid

	local function player() return world.Game.GetPlayer() end

	local function enterBox(self)
		world.Game.DisablePlayerControls(true, true, true, true)
		world.Game.ForceFirstPerson()
		world.ObjectReference.MoveTo(player(), self.PlayerCoffinMarker)
	end

	-- the DB10 block runs right after the DB04 block ends, as in the one Papyrus handler
	local function db10Start(self)
		local nazir = world.ReferenceAlias.GetReference(self.pNazirAlias)
		if nazir and world.Actor.IsInCombat(nazir) then return false end
		if world.Quest.GetCurrentStageID(self.DB10) ~= 50 or self.pCoffinEscape ~= 0 then return false end
		enterBox(self)
		return true
	end

	-- stage -> { wait before it, action, next stage }
	local steps = {
		[L.Db04Close] = { 1.0, function(self)
			world.Sound.Play(self.CoffinCloseSound, self.Coffin)
			world.ObjectReference.Disable(self.DBSanc_NMCoffinLightToggle, false)
			world.ImageSpaceModifier.ApplyCrossFade(self.NMCoffinBlackIS, 1.25)
		end, L.Db04Sealed },
		[L.Db04Sealed] = { 1.25, function(self)
			world.Quest.SetCurrentStageID(self.db04, 20)
			rt.call(self.pNazirAlias, "TryToStopCombat")
			world.Actor.StopCombatAlarm(player())
			rt.call(self.pCiceroAlias, "TryToMoveTo", self.pCiceroOutChamberMarker)
			world.Scene.Start(self.pCiceroNightMotherScene)
			self.pInCoffin = 1
		end, L.Done },
		[L.Db10Close] = { 1.0, function(self)
			world.Sound.Play(self.CoffinCloseSound, self.Coffin)
			world.ImageSpaceModifier.ApplyCrossFade(self.NMCoffinBlackIS, 1.25)
		end, L.Db10Crash },
		[L.Db10Crash] = { 2.0, function(self)
			world.Sound.Play(self.CoffinCrashSound, self.Coffin)
			rt.set(self.DB10, "NazirStand", 1) -- pDB10Script's property, through the bare quest ref
			world.ObjectReference.PlayAnimation(self.Body, "playanim02")
		end, L.Db10Sleep },
		[L.Db10Sleep] = { 9.0, function(self) world.Scene.Start(self.NightMotherSleepScene) end, L.Db10Wake },
		[L.Db10Wake] = { 2.0, function(self) world.ObjectReference.PlayAnimation(self.Body, "playanim01") end, L.Db10Flood },
		[L.Db10Flood] = { 5.0, function(self)
			world.ImageSpaceModifier.ApplyCrossFade(self.NMCoffinFullBlackIS, 0.25)
			rt.call(self.pBabetteAlias, "TryToEnable")
			world.ObjectReference.Enable(self.NightMotherCoffinWater, false)
			world.ObjectReference.Enable(self.NightMotherCorpseWater, false)
			rt.call(self.pNazirAlias, "TryToMoveTo", self.NazirLakeMarker)
			rt.call(self.pBabetteAlias, "TryToMoveTo", self.BabetteLakeMarker)
			world.Quest.SetCurrentStageID(self.DB10, 55)
			world.ObjectReference.Disable(self.DBSanc_NMCoffinLightToggle, false)
		end, L.Db10Lake },
		[L.Db10Lake] = { 10.0, function(self)
			world.ObjectReference.MoveTo(player(), self.PlayerLakeMarker, 0.0, 0.0, 0.0, true)
			world.Scene.Start(self.NazirBabetteScene)
			self.pCoffinEscape = 1
		end, L.Done },
	}

	local function enter(self, stage)
		self.lid = stage
		local s = steps[stage]
		if s then self.lidT = s[1] end
	end

	function C:OnTriggerEnter(akActionRef)
		if self.lid ~= L.Idle and self.lid ~= L.Done then
			trace("OnTriggerEnter dropped, lid " .. self.lid.name)
			return
		end
		local race = world.Actor.GetRace(player())
		if race == self.WerewolfBeastRace or race == self.DLC1VampireBeastRace then return end
		if akActionRef ~= player() then return end
		if self.pInCoffin == 0 and world.Quest.GetCurrentStageID(self.db04) == 10 then
			trace("DB04: into the coffin")
			enter(self, L.Db04Close)
			enterBox(self)
		elseif db10Start(self) then
			trace("DB10: into the coffin")
			enter(self, L.Db10Close)
		end
	end

	function C:OnTick()
		if self.lid == L.Idle or self.lid == L.Done or self.lidT > 0 then return end
		local stage = self.lid
		local s = steps[stage]
		enter(self, s[3])
		trace(stage.name)
		s[2](self)
		if stage == L.Db04Sealed and db10Start(self) then
			trace("DB10 after DB04: into the coffin")
			enter(self, L.Db10Close)
		end
	end
end
