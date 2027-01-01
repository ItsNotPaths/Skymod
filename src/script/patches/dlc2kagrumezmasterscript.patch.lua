-- pex: default.onactivate b195ba06
-- pex: fight1.onactivate 27d36da3
-- pex: fight2.onactivate e28cda60
-- pex: fight3.onactivate 73d7cd88
-- default.OnActivate picked a fight by the gem pattern, went to that state, then ran a wait-laden
-- startup (3 s, 2 s, and for fight1 two more). Each fightN.OnActivate counted kills and, at 6/7/5,
-- waited 2 s and reset to default. Now a step list plus a timer runs the startup in the fight
-- state's OnTick, and the kill-done wait is one more timer on the same field.
local rt = require('skymod.rt')
local world = require('skymod.world')

-- hasGem is a Bool property; Papyrus compared it to 0/1, so normalize here.
local function gem(self, n) return rt.get(self["gem0" .. n .. "Script"], "hasGem") and 1 or 0 end

local function which_fight(self)
	if not self.fight1Done and gem(self, 1) == 0 and gem(self, 2) == 0 and gem(self, 3) == 0
		and gem(self, 4) == 1 and gem(self, 5) == 0 and gem(self, 6) == 0 and gem(self, 7) == 0
		and gem(self, 8) == 0 and gem(self, 9) == 1 then
		return 1
	end
	if self.fight1Done and not self.fight2Done and gem(self, 1) == 0 and gem(self, 2) == 1
		and gem(self, 3) == 0 and gem(self, 4) == 0 and gem(self, 5) == 0 and gem(self, 6) == 0
		and gem(self, 7) == 0 and gem(self, 8) == 1 and gem(self, 9) == 1 then
		return 2
	end
	if self.fight1Done and self.fight2Done and not self.fight3Done and gem(self, 1) == 1
		and gem(self, 2) == 0 and gem(self, 3) == 0 and gem(self, 4) == 0 and gem(self, 5) == 1
		and gem(self, 6) == 0 and gem(self, 7) == 1 and gem(self, 8) == 0 and gem(self, 9) == 1 then
		return 3
	end
	return nil
end

local START = {
	fight1 = {
		{ wait = 3.0, fn = function(self) self:gemsGoToFightState(); world.ObjectReference.PlayAnimation(self.Console, "stage2") end },
		{ wait = 2.0, fn = function(self)
			world.ObjectReference.PlayAnimation(self.Console, "stage3")
			rt.call(self.Console, "RampRumble", 1, 3, 1500)
			world.ObjectReference.Enable(self.LightEnablerFight01)
			world.Sound.Play(self.StoneWallFast, self)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformL, "fToggleBlend", 1)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformR, "fToggleBlend", 1)
			world.ObjectReference.Enable(self.EncounterEnableMarkerFight01)
		end },
		{ wait = 1.0, fn = function(self)
			world.ObjectReference.Activate(self.Gate01, self.Gate01)
			world.ObjectReference.Activate(self.Gate02, self.Gate02)
			world.ObjectReference.Activate(self.Gate03, self.Gate03)
			world.ObjectReference.Activate(self.AmbushTriggerFight01, self.AmbushTriggerFight01)
		end },
		{ wait = 4.0, fn = function(self)
			self.wallSoundLoop = world.Sound.Play(self.StoneWallSlowLoop, self)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformL, "fDampRate", 0.0008)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformR, "fDampRate", 0.0008)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformL, "fToggleBlend", 0)
			world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformR, "fToggleBlend", 0)
		end },
	},
	fight2 = {
		{ wait = 3.0, fn = function(self) self:gemsGoToFightState(); world.ObjectReference.PlayAnimation(self.Console, "stage2") end },
		{ wait = 2.0, fn = function(self)
			world.ObjectReference.PlayAnimation(self.Console, "stage3")
			rt.call(self.Console, "RampRumble", 1, 3, 1500)
			world.ObjectReference.Enable(self.EncounterEnableMarkerFight02)
			world.ObjectReference.Enable(self.LightEnablerFight02)
			world.ObjectReference.Activate(self.Fight2WallActivator, self.Fight2WallActivator)
			world.ObjectReference.Enable(self.CollisionEnablerFight02)
			world.ObjectReference.Activate(self.AmbushTriggerFight02, self.AmbushTriggerFight02)
			world.ObjectReference.Activate(self.Gate01, self.Gate01)
			world.ObjectReference.Activate(self.Gate02, self.Gate02)
			world.ObjectReference.Activate(self.Gate03, self.Gate03)
		end },
	},
	fight3 = {
		{ wait = 3.0, fn = function(self) self:gemsGoToFightState(); world.ObjectReference.PlayAnimation(self.Console, "stage2") end },
		{ wait = 2.0, fn = function(self)
			world.ObjectReference.PlayAnimation(self.Console, "stage3")
			rt.call(self.Console, "RampRumble", 1, 4, 1500)
			world.ObjectReference.Enable(self.LightEnablerFight03)
			world.ObjectReference.PlayAnimation(self.Fight3platforms, "stage1")
			world.ObjectReference.Enable(self.CollisionEnablerFight03)
			self.waterSoundLoop = world.Sound.Play(self.WaterRiseDrainLoop, self)
			world.ObjectReference.TranslateTo(self.Fight3water, 4823.4160, 250.8519, -518.4196, 0, 0, 0, 50.0)
			world.ObjectReference.Enable(self.WaterSoundMarker01)
			world.ObjectReference.Enable(self.WaterSoundMarker02)
			world.Sound.StopInstance(self.waterSoundLoop)
			world.ObjectReference.Enable(self.EncounterEnableMarkerFight03)
			world.ObjectReference.Activate(self.Fight3SparksTrigger, self.Fight3SparksTrigger)
			world.ObjectReference.Activate(self.AmbushTriggerFight03, self.AmbushTriggerFight03)
			world.ObjectReference.Activate(self.Gate01, self.Gate01)
			world.ObjectReference.Activate(self.Gate02, self.Gate02)
			world.ObjectReference.Activate(self.Gate03, self.Gate03)
		end },
	},
}

local FINISH = {
	fight1 = function(self)
		world.ObjectReference.Activate(self.Gate01, self.Gate01)
		world.ObjectReference.Activate(self.Gate02, self.Gate02)
		world.ObjectReference.Activate(self.Gate03, self.Gate03)
		world.ObjectReference.Disable(self.LightEnablerFight01)
		world.Sound.StopInstance(self.wallSoundLoop)
		world.Sound.Play(self.StoneWallFast, self)
		world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformL, "fDampRate", 0.03)
		world.ObjectReference.SetAnimationVariableFloat(self.Fight1PlatformR, "fDampRate", 0.03)
		world.ObjectReference.Disable(self.CollisionEnablerExitGates)
		world.ObjectReference.Activate(self.ExitGate01, self.ExitGate01)
		world.ObjectReference.Activate(self.ExitGate02, self.ExitGate02)
		world.ObjectReference.Disable(self.CollisionEnablerExitGates)
		world.ObjectReference.Activate(self.PrizeGate01, self.PrizeGate01)
		world.ObjectReference.PlayAnimation(self.Console, "Stage4")
		self:gemsReset()
	end,
	fight2 = function(self)
		world.ObjectReference.Activate(self.Gate01, self.Gate01)
		world.ObjectReference.Activate(self.Gate02, self.Gate02)
		world.ObjectReference.Activate(self.Gate03, self.Gate03)
		world.ObjectReference.Disable(self.LightEnablerFight02)
		world.ObjectReference.Activate(self.Fight2WallActivator, self.Fight2WallActivator)
		world.ObjectReference.Activate(self.Fight2TrapDisabler, self.Fight2TrapDisabler)
		world.ObjectReference.Disable(self.CollisionEnablerFight02)
		world.ObjectReference.Activate(self.ExitGate01, self.ExitGate01)
		world.ObjectReference.Activate(self.ExitGate02, self.ExitGate02)
		world.ObjectReference.Disable(self.CollisionEnablerExitGates)
		world.ObjectReference.Activate(self.PrizeGate02, self.PrizeGate02)
		world.ObjectReference.PlayAnimation(self.Console, "Stage4")
		self:gemsReset()
	end,
	fight3 = function(self)
		world.ObjectReference.Activate(self.Gate01, self.Gate01)
		world.ObjectReference.Activate(self.Gate02, self.Gate02)
		world.ObjectReference.Activate(self.Gate03, self.Gate03)
		world.ObjectReference.Disable(self.LightEnablerFight03)
		self.waterSoundLoop = world.Sound.Play(self.WaterRiseDrainLoop, self)
		world.ObjectReference.TranslateTo(self.Fight3water, 4823.4160, 250.8519, -640, 0, 0, 0, 50.0)
		world.ObjectReference.Disable(self.WaterSoundMarker01)
		world.ObjectReference.Disable(self.WaterSoundMarker02)
		world.Sound.StopInstance(self.waterSoundLoop)
		world.ObjectReference.Activate(self.Fight3SparksTrigger, self.Fight3SparksTrigger)
		world.ObjectReference.PlayAnimation(self.Fight3platforms, "stage2")
		world.ObjectReference.Disable(self.CollisionEnablerFight03)
		world.ObjectReference.Activate(self.ExitGate01, self.ExitGate01)
		world.ObjectReference.Activate(self.ExitGate02, self.ExitGate02)
		world.ObjectReference.Disable(self.CollisionEnablerExitGates)
		world.ObjectReference.Activate(self.PrizeGate03, self.PrizeGate03)
		world.ObjectReference.PlayAnimation(self.Console, "Stage4")
		world.Quest.SetCurrentStageID(self.dlc2KagrumezQST, 250)
		world.Location.SetCleared(self.KagrumezLocation)
		self:gemsReset()
		rt.call(self.KagrumezGem01, "tryToClear")
		rt.call(self.KagrumezGem02, "tryToClear")
		rt.call(self.KagrumezGem03, "tryToClear")
		rt.call(self.KagrumezGem04, "tryToClear")
		rt.call(self.KagrumezGem05, "tryToClear")
	end,
}

local function run_start(self, steps)
	while true do
		if self.kagT > 0 then return end
		local s = steps[self.kagStep]
		if not s then break end
		s.fn(self)
		self.kagStep = self.kagStep + 1
		local nxt = steps[self.kagStep]
		if nxt then self.kagT = self.kagT + nxt.wait end
	end
	self.kagStep = 0
end

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.kagStep = rt.int(0) -- 0 idle, else the index into START[state]
	C.__vars.kagT = rt.timer(0.0)
	C.__vars.kagFinishing = rt.bool(false)
	local Default = rt.state(C, "default")
	local Fight1 = rt.state(C, "fight1")
	local Fight2 = rt.state(C, "fight2")
	local Fight3 = rt.state(C, "fight3")

	function Default:OnActivate(Actronaut)
		local n = which_fight(self)
		if not n then return end
		self:GotoState("fight" .. n)
		world.ObjectReference.PlayAnimation(self.Console, "stage1")
		rt.call(self.fightCountGlobal, "SetValueInt", 0)
		world.ObjectReference.Activate(self.ExitGate01, self.ExitGate01)
		world.ObjectReference.Activate(self.ExitGate02, self.ExitGate02)
		world.ObjectReference.Enable(self.CollisionEnablerExitGates)
		if n == 2 then world.ObjectReference.Disable(self.EncounterEnableMarkerFight01) end
		if n == 3 then world.ObjectReference.Disable(self.EncounterEnableMarkerFight02) end
		local steps = START["fight" .. n]
		self.kagStep = 1
		self.kagT = steps[1].wait -- fresh run: kagT may have drifted since the last one
		self:OnTick()
	end

	local function on_kill(self, name, doneCount)
		self.enemiesKilled = rt.call(self.fightCountGlobal, "GetValueInt")
		if rt.call(self.fightCountGlobal, "GetValueInt") ~= doneCount then return end
		rt.call(self.fightCountGlobal, "SetValueInt", 0)
		self[name] = true
		self.kagFinishing = true
		self.kagT = 2.0 -- fresh wait: kagT idled since the startup steps finished
	end

	function Fight1:OnActivate(Actronaut) on_kill(self, "fight1Done", 6) end
	function Fight2:OnActivate(Actronaut) on_kill(self, "fight2Done", 7) end
	function Fight3:OnActivate(Actronaut) on_kill(self, "fight3Done", 5) end

	local function fight_tick(self, name)
		if self.kagFinishing then
			if self.kagT > 0 then return end
			self.kagFinishing = false
			self:GotoState("default")
			FINISH[name](self)
			return
		end
		if self.kagStep > 0 then run_start(self, START[name]) end
	end

	function Fight1:OnTick() fight_tick(self, "fight1") end
	function Fight2:OnTick() fight_tick(self, "fight2") end
	function Fight3:OnTick() fight_tick(self, "fight3") end
end
