-- pex: shiftback 88a7521d bc91518d
-- pex: actuallyshiftbackifnecessary e8e5eae9 999c8a6c
-- pex: onanimationevent e41b841d 571dffc7
-- ShiftBack polled bIsSynced every 0.1 s, then ActuallyShiftBackIfNecessary turned the Vampire
-- Lord back: it waited for PlayerVampireQuest.VampireProgression (a 2 s fade) and ended on a 5 s
-- wait. It is now the run `back`, stepped by OnTick in "Busy"; callers wait while it is not Idle.
-- OnAnimationEvent needs no change: its TransformToHuman branch is the only one that starts the run.
local rt = require('skymod.rt')
local world = require('skymod.world')

local REMOVED = { "LeveledDrainSpell", "LeveledAbility", "LeveledRaiseDeadSpell", "DLC1VampiresGrip",
	"DLC1ConjureGargoyleLeftHand", "DLC1CorpseCurse", "DLC1VampireDetectLife", "DLC1VampireMistForm",
	"DLC1VampireBats", "DLC1SupernaturalReflexes", "DLC1NightCloak", "DLC1Revert", "DLC1VampireLordSunDamage" }
local DISPELLED = { "DLC1VampireDetectLife", "DLC1VampireMistForm", "DLC1SupernaturalReflexes", "DLC1Revert", "VampireHuntersSight" }
local JEWELRY = { "pDLC1nVampireNecklaceBats", "pDLC1nVampireNecklaceGargoyle", "pDLC1nVampireRingBeast", "pDLC1nVampireRingErudite" }

return function(C)
	C.Back = rt.sequence("Idle", "Synced", "Progressing", "Settling")
	local B = C.Back
	C.__vars.back, C.__vars.back_t = B.Idle, rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "Busy")

	local function player() return world.Game.GetPlayer() end
	local function busy(self)
		if self:GetState() ~= "Busy" then self:GotoState("Busy") end
	end

	function C:ShiftBack()
		self.__tryingToShiftBack = true
		if self.back ~= B.Idle then return end
		self.back = B.Synced
		busy(self)
		self:OnTick()
	end

	function C:ActuallyShiftBackIfNecessary()
		local p = player()
		if self.__shiftingBack then return end
		self.__shiftingBack = true
		world.ActorBase.SetInvulnerable(world.Actor.GetActorBase(p), true)
		world.Actor.SetGhost(p, true)
		if not self.DLC1HasLightfoot then world.Actor.RemovePerk(p, self.Lightfoot) end
		self:UnregisterForEvents()
		world.GlobalVariable.SetValue(self.DCL1VampireLevitateStateGlobal, 1)
		world.Game.SetInChargen(true, true, false)
		world.Form.UnregisterForUpdate(self)
		if world.Actor.IsDead(p) then return end
		self.back = B.Progressing
		busy(self)
		world.ImageSpaceModifier.Apply(self.VampireChange)
		world.Sound.Play(self.VampireIMODSound, p)
		world.EffectShader.Play(self.DLC1VampireChangeBackFXS, p, 12.0)
		local dispel = self.VampireDispelList
		for i = 0, world.FormList.GetSize(dispel) - 1 do
			local gone = rt.cast(world.FormList.GetAt(dispel, i), "Spell")
			if gone then world.Actor.DispelSpell(p, gone) end
		end
		self.CurrentEquippedLeftSpell = world.Actor.GetEquippedSpell(p, 0)
		local generic = rt.cast(self.DialogueGenericVampire, "VampireQuestScript")
		generic.LastLeftHandSpell = self.CurrentEquippedLeftSpell
		if world.Actor.GetEquippedSpell(p, 2) == self.DLC1Revert then
			generic.LastPower = self.DLC1VampireBats
		else
			generic.LastPower = world.Actor.GetEquippedSpell(p, 2)
		end
		for _, name in ipairs(REMOVED) do
			if self[name] then world.Actor.RemoveSpell(p, self[name]) end
		end
		for _, name in ipairs(DISPELLED) do
			if self[name] then world.Actor.DispelSpell(p, self[name]) end
		end
		world.Actor.RemoveSpell(p, self.DLC1AbVampireFloatBodyFX)
		for _, name in ipairs(JEWELRY) do
			if self[name] then world.GlobalVariable.SetValue(self[name], 0) end
		end
		rt.call(self.PlayerVampireQuest, "VampireProgression", p, rt.get(self.PlayerVampireQuest, "VampireStatus"))
	end

	-- the rest of ActuallyShiftBackIfNecessary, once the progression's fade is over
	local function change_back(self)
		local p = player()
		local health = world.Actor.GetActorValue(p, "Health")
		if health <= 70 then world.Actor.RestoreActorValue(p, "Health", 70 - health) end
		world.ObjectReference.RemoveItem(p, self.DLC1VampireLordArmor, 2, true)
		world.Actor.SetRace(p, rt.cast(self.VampireTrackingQuest, "DLC1VampireTrackingQuest").PlayerRace)
		world.EffectShader.Stop(self.DLC1VampireChangeBackFXS, p)
		world.EffectShader.Play(self.DLC1VampireChangeBack02FXS, p, 0.1)
		world.Game.ShowFirstPersonGeometry(true)
		world.Actor.SetAttackActorOnSight(p, false)
		world.Faction.SetPlayerEnemy(self.HunterFaction, false)
		world.Actor.RemoveFromFaction(p, self.PlayerVampireFaction)
		for i = 0, world.FormList.GetSize(self.CrimeFactions) - 1 do
			local ref = rt.cast(world.FormList.GetAt(self.CrimeFactions, i), "Faction")
			if ref then world.Faction.SetPlayerEnemy(ref, false) end
		end
		world.Game.SetPlayerReportCrime(true)
	end

	function Busy:OnTick()
		if self.back == B.Synced then
			if world.ObjectReference.GetAnimationVariableBool(player(), "bIsSynced") then return end
			self.back = B.Idle -- ActuallyShiftBackIfNecessary starts the next stage unless it bails out
			self.__shiftingBack = false
			self:ActuallyShiftBackIfNecessary()
		end
		if self.back == B.Progressing then
			if self.PlayerVampireQuest.prog.name ~= "Idle" then return end
			self.back = B.Settling
			self.back_t = 5.0 -- give the set race event a chance to come back
			change_back(self)
		end
		if self.back == B.Settling and self.back_t <= 0 then self.back = B.Idle end
		if self.back == B.Idle then self:GotoState("") end
	end
end
