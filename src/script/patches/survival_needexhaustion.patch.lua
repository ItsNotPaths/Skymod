-- pex: incrementneedbytick 69e8d582
-- pex: needupdategametime 6e337cb4
-- pex: applyexhaustionstage 17748494
-- pex: decreaseexhaustion e99ab2ce
-- pex: increaseexhaustion 359f9bef
-- NeedUpdateGameTime paused in IncrementNeedByTick before raising exhaustion. It is now called
-- again as each pause of the base's update run ends; the pre-pause facts are `update*` fields.
-- ApplyExhaustionStage, IncreaseExhaustion and DecreaseExhaustion need no change: the stage spell
-- no longer blocks them (Survival_NeedBase.ApplyNeedStagePlayerEffects).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local function hours() return world.Utility.GetCurrentGameTime() * 24 end

	function C:IncrementNeedByTick(rateReductionMultiplier)
		if self:PauseNeedTick("Settling", 1.0) then return end
		if self.firstUpdate then
			self.lastTimeInGameHours = hours()
			return world.GlobalVariable.GetValue(self.NeedValue) + 1
		end
		if self:PauseNeedTick("Counting", 0.1) then return end
		local now = hours()
		local amount = self:GetAmountToIncrementBy(self:GetTicks(now, self.lastTimeInGameHours), rateReductionMultiplier)
		if world.Actor.IsOverEncumbered(self.PlayerRef) then
			amount = amount * world.GlobalVariable.GetValue(self.Survival_ExhaustionOverEncumberedMult)
		end
		local value = self:IncrementNeed(world.GlobalVariable.GetValue(self.NeedValue), amount, -1.0)
		self.lastTimeInGameHours = now
		return value
	end

	local function racial_bonus(self)
		local race = world.ActorBase.GetRace(world.Actor.GetActorBase(self.PlayerRef))
		if world.FormList.HasForm(self.Survival_ExhaustionResistRacesMajor, race) then return world.GlobalVariable.GetValue(self.Survival_RacialBonusMajor) end
		if world.FormList.HasForm(self.Survival_ExhaustionResistRacesMinor, race) then return world.GlobalVariable.GetValue(self.Survival_RacialBonusMinor) end
		return 0.0
	end

	function C:NeedUpdateGameTime()
		if self.updating.name == "Idle" then
			self.updateAfterSleep = self.detectedSleepEvent
			if rt.get(self.conditions, "isInPlaneOfOblivion") then
				self.lastTimeInGameHours = hours()
				return
			end
			if self.playerSleeping then
				self.playerSleeping = false
				self.lastTimeInGameHours = hours()
				return
			end
			self.updateBonus = racial_bonus(self)
		end
		local value = self:IncrementNeedByTick(self.updateBonus)
		if not value then return end -- paused
		self:ApplyExhaustionStage(value, self.lastValue, self:CanGetRestedBonus(false))
		local addled = self.Survival_AfflictionAddled
		if not self.updateAfterSleep and value >= self.needStage5Value and not world.Actor.HasSpell(self.PlayerRef, addled)
			and world.Utility.RandomFloat() <= world.GlobalVariable.GetValue(self.Survival_AfflictionExhaustionChance) then
			world.Message.Show(self.Survival_AfflictionAddledMsg)
			world.Actor.AddSpell(self.PlayerRef, addled, false)
		end
		self.lastValue = value
	end
end
