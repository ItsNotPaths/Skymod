-- pex: endsigdisbattle d7d60703
-- pex: assessduplicates 26543576
-- pex: duplicate 9106e20e
-- pex: updateloop 8ec17a3b
-- Duplicate is the same banish/place/summon beat as dunGeirmundsBossBattle, gated by battleActive
-- instead of a boss health stage, three duplicates instead of two, one extra 0.5s beat before the
-- 2s one. EndSigdisBattle called DismissDuplicate on the three duplicates one at a time on its own
-- thread (a plain function call, not a new thread, so each 1s fade blocked the next call); here it
-- starts duplicate N, waits for its `dismissing` fact to clear, then moves to N+1.
-- lastDuplicationTime becomes a stopwatch.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.Stage = rt.sequence("Idle", "Ghost", "Disable", "Place", "Finish")
	C.__vars.dupStage = C.Stage.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.notBattle = rt.bool(false)
	C.__vars.sinceDup = rt.stopwatch(0.0)
	C.__vars.pollT = rt.timer(0.0)

	local End = rt.sequence("Idle", "Prep", "Dismiss", "Finish")
	C.__vars.endStage = End.Idle
	C.__vars.endT = rt.timer(0.0)
	C.__vars.dismissIdx = rt.int(1)     -- which of the three duplicates is being dismissed
	C.__vars.dismissStarted = rt.bool(false)

	local S = C.Stage
	local function dead(actor) return actor and world.Actor.IsDead(actor) end
	local dupSteps = {}
	dupSteps[S.Ghost] = function(self)
		self.notBattle = not self.battleactive
		if self.notBattle then return S.Finish end
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.Actor.SetActorValue(actor, "Variable06", 1.0)
			world.Actor.EvaluatePackage(actor)
			world.Actor.SetGhost(actor, true)
			world.ObjectReference.PlaceAtMe(actor, self.BanishFX)
		end
		self.t = self.t + 0.5
		return S.Disable
	end
	dupSteps[S.Disable] = function(self)
		self:TryToDisable()
		self.t = self.t + 2.0
		return S.Place
	end
	dupSteps[S.Place] = function(self)
		self.Duplicate1Actor = world.ObjectReference.PlaceActorAtMe(self.Duplicate1SetupPoint, self.DuplicateActorBase, self.DuplicateLevelMod, self.DuplicateEncZone)
		world.ReferenceAlias.ForceRefTo(self.Duplicate1Alias, self.Duplicate1Actor)
		if self.Duplicate1Actor then world.ObjectReference.Disable(self.Duplicate1Actor) end
		self.Duplicate2Actor = world.ObjectReference.PlaceActorAtMe(self.Duplicate2SetupPoint, self.DuplicateActorBase, self.DuplicateLevelMod, self.DuplicateEncZone)
		world.ReferenceAlias.ForceRefTo(self.Duplicate2Alias, self.Duplicate2Actor)
		if self.Duplicate2Actor then world.ObjectReference.Disable(self.Duplicate2Actor) end
		self.Duplicate3Actor = world.ObjectReference.PlaceActorAtMe(self.Duplicate3SetupPoint, self.DuplicateActorBase, self.DuplicateLevelMod, self.DuplicateEncZone)
		world.ReferenceAlias.ForceRefTo(self.Duplicate3Alias, self.Duplicate3Actor)
		if self.Duplicate3Actor then world.ObjectReference.Disable(self.Duplicate3Actor) end

		local function swap(aName, bName, near)
			local a, b = self[aName], self[bName]
			if near and world.ObjectReference.GetDistance(a, near) < world.ObjectReference.GetDistance(b, near) then
				self[aName], self[bName] = b, a
			end
		end
		local player = world.Game.GetPlayer()
		swap("Position1", "Position6", player)
		swap("Position2", "Position6", player)
		swap("Position3", "Position6", player)
		swap("Position4", "Position6", player)
		swap("Position5", "Position6", player)
		local actor = world.ReferenceAlias.GetReference(self)
		swap("Position1", "Position5", actor)
		swap("Position2", "Position5", actor)
		swap("Position3", "Position5", actor)
		swap("Position4", "Position5", actor)

		local spot = world.Utility.RandomInt(1, 4)
		if spot == 1 then
			if actor then world.ObjectReference.MoveTo(actor, self.Position1) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position2) end
			if self.Duplicate2Actor then world.ObjectReference.MoveTo(self.Duplicate2Actor, self.Position3) end
			if self.Duplicate3Actor then world.ObjectReference.MoveTo(self.Duplicate3Actor, self.Position4) end
		elseif spot == 2 then
			if actor then world.ObjectReference.MoveTo(actor, self.Position2) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position3) end
			if self.Duplicate2Actor then world.ObjectReference.MoveTo(self.Duplicate2Actor, self.Position4) end
			if self.Duplicate3Actor then world.ObjectReference.MoveTo(self.Duplicate3Actor, self.Position5) end
		elseif spot == 3 then
			if actor then world.ObjectReference.MoveTo(actor, self.Position3) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position4) end
			if self.Duplicate2Actor then world.ObjectReference.MoveTo(self.Duplicate2Actor, self.Position5) end
			if self.Duplicate3Actor then world.ObjectReference.MoveTo(self.Duplicate3Actor, self.Position1) end
		else -- spot == 4; Papyrus sends Duplicate3 to Position3 here, not the +3 pattern
			if actor then world.ObjectReference.MoveTo(actor, self.Position4) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position5) end
			if self.Duplicate2Actor then world.ObjectReference.MoveTo(self.Duplicate2Actor, self.Position1) end
			if self.Duplicate3Actor then world.ObjectReference.MoveTo(self.Duplicate3Actor, self.Position3) end
		end

		if dead(actor) then
			if self.Duplicate1Actor then world.ObjectReference.Disable(self.Duplicate1Actor) end
			if self.Duplicate2Actor then world.ObjectReference.Disable(self.Duplicate2Actor) end
			if self.Duplicate3Actor then world.ObjectReference.Disable(self.Duplicate3Actor) end
		else
			local ref = world.ReferenceAlias.GetReference(self.SummonFXManager)
			if ref then world.ObjectReference.Activate(ref, player) end
		end
		if actor then world.ObjectReference.PlaceAtMe(actor, self.SummonFX) end
		self.t = self.t + 1.0
		return S.Finish
	end
	dupSteps[S.Finish] = function(self)
		if not self.notBattle then
			local actor = world.ReferenceAlias.GetReference(self)
			if actor then
				world.Actor.SetGhost(actor, false)
				world.Actor.SetActorValue(actor, "Variable06", 0.0)
				world.ObjectReference.Enable(actor, true)
				world.Actor.EquipItem(actor, self.GauldurBlackbow, true, false)
				world.Actor.EvaluatePackage(actor)
				world.Actor.StartCombat(actor, world.Game.GetPlayer())
			end
		end
		self.sinceDup = 0.0
		self.DuplicationUses = self.DuplicationUses + 1
		return S.Idle
	end

	function C:Duplicate()
		if self.dupStage ~= S.Idle then return end
		self.dupStage = S.Ghost
		self.t = 0.0
		local ref = world.ReferenceAlias.GetReference(self.BanishFXManager)
		if ref then world.ObjectReference.Activate(ref, world.Game.GetPlayer()) end -- dismiss surviving duplicates
	end

	function C:AssessDuplicates()
		local actor = world.ReferenceAlias.GetReference(self)
		if not actor or world.Actor.GetActorValue(actor, "Health") <= 0 or self.BlockHitTesting then return end
		self.BlockHitTesting = true
		if self.threshold == 0 and world.Actor.GetActorValuePercentage(actor, "Health") <= 0.75 then
			self.threshold = 1
			self.DuplicationUsesLastThreshold = self.DuplicationUses
			if self.DuplicationUses == 1 then self:Duplicate() end
		elseif self.threshold == 1 and world.Actor.GetActorValuePercentage(actor, "Health") <= 0.5 then
			self.threshold = 2
			if self.DuplicationUses == self.DuplicationUsesLastThreshold then
				self:Duplicate()
			else
				self.DuplicationUsesLastThreshold = self.DuplicationUses
				if self.DuplicationUses == 2 then self:Duplicate() end
			end
		elseif self.threshold == 2 and world.Actor.GetActorValuePercentage(actor, "Health") <= 0.25 then
			self.threshold = 3
			if self.DuplicationUses == self.DuplicationUsesLastThreshold then
				self:Duplicate()
			else
				self.DuplicationUsesLastThreshold = self.DuplicationUses
				if self.DuplicationUses == 3 then self:Duplicate() end
			end
		end
		self.BlockHitTesting = false
	end

	function C:UpdateLoop()
		if self.InUpdateLoop then return end
		self.InUpdateLoop = true
		self.pollT = 0.0
	end

	-- EndSigdisBattle: see dungeirmundsbossduplicates.patch.lua for `dismissing`.
	local function dup(self, idx)
		return rt.cast(self["Duplicate" .. idx .. "Actor"], "dungeirmundsbossduplicates")
	end
	local endSteps = {}
	endSteps[End.Prep] = function(self)
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.Actor.SetGhost(actor, true)
			world.ObjectReference.PlaceAtMe(actor, self.BanishFX)
			world.ObjectReference.Disable(actor, false)
			world.Actor.Resurrect(actor)
			world.Actor.SetActorValue(actor, "Health", 10.0)
			world.ObjectReference.MoveTo(actor, world.ObjectReference.GetLinkedRef(actor, self.LinkCustom02))
		end
		self.endT = self.endT + 1.0
		self.dismissIdx = 1
		return End.Dismiss
	end
	endSteps[End.Dismiss] = function(self)
		if self.dismissIdx > 3 then
			local actor = world.ReferenceAlias.GetReference(self)
			if actor then world.ObjectReference.PlaceAtMe(actor, self.SummonFX) end
			self.endT = self.endT + 1.0
			return End.Finish
		end
		if not self.dismissStarted then
			self.dismissStarted = true
			if self.dismissIdx == 1 then
				local ref = world.ReferenceAlias.GetReference(self.BanishFXManager)
				if ref then world.ObjectReference.Activate(ref, world.Game.GetPlayer()) end
			end
			local d = dup(self, self.dismissIdx)
			if d then rt.call(d, "DismissDuplicate") end
		end
		local d = dup(self, self.dismissIdx)
		if d and d.dismissing then
			self.endT = 0.0 -- still fading; hold at zero, don't drift while polling
			return nil
		end
		self.dismissIdx = self.dismissIdx + 1
		self.dismissStarted = false
		self.endT = 0.0 -- next duplicate starts on the next tick
		return nil
	end
	endSteps[End.Finish] = function(self)
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then
			world.ObjectReference.Enable(actor, true)
			world.Actor.SetAlpha(actor, 0.33, false)
			world.ActorBase.SetEssential(world.Actor.GetActorBase(actor), true)
			world.Actor.SetNoBleedoutRecovery(actor, true)
			world.Actor.DamageActorValue(actor, "Health", 10000.0)
		end
		self.battleactive = false
		world.Quest.SetCurrentStageID(self.dunGauldursonQST, 129)
		self.dismissStarted = false
		return "done"
	end

	function C:EndSigdisBattle()
		if self.endStage ~= End.Idle then return end
		self.endStage = End.Prep
		self.endT = 0.0
	end

	function C:OnTick()
		while self.dupStage ~= S.Idle and self.t <= 0 do
			self.dupStage = dupSteps[self.dupStage](self)
		end
		while self.endStage ~= End.Idle and self.endT <= 0 do
			local nxt = endSteps[self.endStage](self)
			if not nxt then break end
			self.endStage = nxt == "done" and End.Idle or nxt
		end
		if self.InUpdateLoop and self.pollT <= 0 then
			if not self.battleactive then
				self.InUpdateLoop = false
			else
				if self.sinceDup >= 35 then
					self:Duplicate()
				elseif dead(self.Duplicate1Actor) and dead(self.Duplicate2Actor) and self.sinceDup >= 20 then
					self:Duplicate()
				end
				self.pollT = self.pollT + 1.0
			end
		end
	end
end
