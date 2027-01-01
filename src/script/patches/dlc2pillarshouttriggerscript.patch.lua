-- pex: gatherspectators be9b5653 d090438f
-- pex: monsterappears 1ddb6662 a78b3353
-- pex: onhit c6847738
-- OnHit ran GatherSpectators (poll DLC2PillarDestroyed:IsStopped, then a now-immediate
-- SendStoryEventAndWait), then StoneExplodes and the stone update, then MonsterAppears (poll the
-- alias fill, minimum 5 s), then EVPAliases and EnableAndActivate. Now one stage field plus a
-- timer carries OnHit's tail through both polls in OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.5)
	C.Stage = rt.sequence("Idle", "Gathering", "Appearing")
	C.__vars.phStage = C.Stage.Idle
	C.__vars.gsT = rt.timer(0.0)
	C.__vars.gsMonster = rt.form("ObjectReference")
	C.__vars.myLinkedStone = rt.form("DLC2StandingStoneScript")
	C.__vars.maT = rt.timer(0.0)
	C.__vars.maCount = rt.int(0)

	function C:GatherSpectators()
		self.gsMonster = world.ObjectReference.GetLinkedRef(self, self.DLC2LinkPillarMonster)
		world.Quest.Stop(self.DLC2PillarDestroyed)
		self.phStage = C.Stage.Gathering
		self.gsT = 0.0
		self:OnTick()
	end

	function C:MonsterAppears()
		if self.myMonster then
			rt.call(self.myMonster, "RegisterPillarShoutTrigger", self)
			world.ObjectReference.Enable(self.myMonster)
			world.ObjectReference.Activate(self.myMonster, self)
		end
		if not self.QuestMonsterAlias then
			self.phStage = C.Stage.Idle
			return self:__finishAppear()
		end
		world.ReferenceAlias.ForceRefTo(self.QuestMonsterAlias, self.myMonster)
		self.maCount = 0
		self.phStage = C.Stage.Appearing
		self.maT = 0.0
		self:OnTick()
	end

	function C:__finishAppear()
		if self.QuestToSetStagesIn and self.QuestStageToSetWhenLurkerSpawned then
			world.Quest.SetCurrentStageID(self.QuestToSetStagesIn, self.QuestStageToSetWhenLurkerSpawned)
		end
		self.monsterAppeared = true
		rt.call(rt.cast(self.DLC2PillarDestroyed, "DLC2PillarDestroyedSpectatorsScript"), "EVPAliases", false)
		self:EnableAndActivate()
	end

	function C:OnTick()
		if self.phStage == C.Stage.Gathering then
			if self.gsT > 0 then return end
			if not world.Quest.IsStopped(self.DLC2PillarDestroyed) then
				self.gsT = self.gsT + 1.0
				return
			end
			self.phStage = C.Stage.Idle
			world.Keyword.SendStoryEventAndWait(self.DLC2PillarDestroyedStart, nil, self, self.gsMonster)
			self:StoneExplodes()
			if self.myLinkedStone then
				rt.set(self.myLinkedStone, "Freed", true)
				world.ObjectReference.SetDestroyed(self.myLinkedStone, false)
			end
			self:MonsterAppears()
		elseif self.phStage == C.Stage.Appearing then
			if self.maT > 0 then return end
			local monster = self.QuestMonsterAlias and world.ReferenceAlias.GetReference(self.QuestMonsterAlias)
			if monster ~= self.myMonster or self.maCount < 5 then
				self.maCount = self.maCount + 1
				self.maT = self.maT + 1.0
				return
			end
			self.phStage = C.Stage.Idle
			self:__finishAppear()
		end
	end

	function C:OnHit(akAggressor, akSource, akProjectile, abPowerAttack, abSneakAttack, abBashAttack, abHitBlocked)
		self.myMonster = world.ObjectReference.GetLinkedRef(self, self.DLC2LinkPillarMonster)
		if self.DoOnce then return end
		if akSource ~= self.DLC2VoiceBendToWill1 and akSource ~= self.DLC2VoiceBendToWill2
			and akSource ~= self.DLC2VoiceBendToWill3 then
			return
		end
		self.DoOnce = true
		local myLinkedToggle = world.ObjectReference.GetLinkedRef(self, self.DLC2LinkPillarToggle)
		self.myLinkedStone = world.ObjectReference.GetLinkedRef(self, self.DLC2LinkPillarStandingStone)
		if self.myLinkedStone then world.ObjectReference.SetDestroyed(self.myLinkedStone, true) end
		if myLinkedToggle then world.ObjectReference.Disable(myLinkedToggle) end
		self:GatherSpectators()
	end
end
