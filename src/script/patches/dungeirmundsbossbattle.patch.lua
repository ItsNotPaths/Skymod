-- pex: assessduplicates 87a5ce1e
-- pex: duplicate 54adce3f
-- pex: ongetup 94a81316
-- pex: updateloop f0c01056 b7f7a6f8
-- Duplicate ran the banish/place/summon beats through three Waits, guarded by duplicationOngoing;
-- now a stage plus one timer. lastDuplicationTime (GetCurrentRealTime, a frozen stub) becomes a
-- stopwatch reset when Duplicate finishes. UpdateLoop's while-poll becomes OnTick at TickRate.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.Stage = rt.sequence("Idle", "Banish", "Place", "Summon", "Finish")
	C.__vars.dupStage = C.Stage.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.dupDead = rt.bool(false)
	C.__vars.sinceDup = rt.stopwatch(0.0) -- real time since the last Duplicate finished
	C.__vars.pollT = rt.timer(0.0)        -- UpdateLoop's Wait(1)
	local S = C.Stage
	local split_tick = C.__fn.ontick -- OnDeath's own wait, from the S6 split

	local function dead(actor) return actor and world.Actor.IsDead(actor) end

	local function swap(self, aName, bName, near)
		local a, b = self[aName], self[bName]
		if near and world.ObjectReference.GetDistance(a, near) < world.ObjectReference.GetDistance(b, near) then
			self[aName], self[bName] = b, a
		end
	end

	local steps = {}
	steps[S.Banish] = function(self)
		local actor = world.ReferenceAlias.GetReference(self)
		self.dupDead = not actor or world.Actor.IsDead(actor)
		if self.dupDead then return S.Finish end -- Place/Summon below no-op when dead; matches EndIf skip
		world.Actor.SetActorValue(actor, "Variable06", 1.0)
		world.Actor.EvaluatePackage(actor)
		world.Actor.SetGhost(actor, true)
		world.ObjectReference.PlaceAtMe(actor, self.BanishFX)
		world.ObjectReference.Disable(actor, true)
		self.t = self.t + 2.0
		return S.Place
	end
	steps[S.Place] = function(self)
		self.Duplicate1Actor = world.ObjectReference.PlaceActorAtMe(self.Duplicate1SetupPoint, self.DuplicateActorBase, self.DuplicateLevelMod, self.DuplicateEncZone)
		world.ReferenceAlias.ForceRefTo(self.Duplicate1Alias, self.Duplicate1Actor)
		if self.Duplicate1Actor then world.ObjectReference.Disable(self.Duplicate1Actor) end
		self.Duplicate2Actor = world.ObjectReference.PlaceActorAtMe(self.Duplicate2SetupPoint, self.DuplicateActorBase, self.DuplicateLevelMod, self.DuplicateEncZone)
		world.ReferenceAlias.ForceRefTo(self.Duplicate2Alias, self.Duplicate2Actor)
		if self.Duplicate2Actor then world.ObjectReference.Disable(self.Duplicate2Actor) end

		local player = world.Game.GetPlayer()
		swap(self, "Position1", "Position4", player)
		swap(self, "Position2", "Position4", player)
		swap(self, "Position3", "Position4", player)
		local actor = world.ReferenceAlias.GetReference(self)
		swap(self, "Position1", "Position3", actor)
		swap(self, "Position2", "Position3", actor)

		if world.Utility.RandomInt(1, 2) == 1 then
			if actor then world.ObjectReference.MoveTo(actor, self.Position1) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position2) end
		else
			if actor then world.ObjectReference.MoveTo(actor, self.Position2) end
			if self.Duplicate1Actor then world.ObjectReference.MoveTo(self.Duplicate1Actor, self.Position1) end
		end
		if self.Duplicate2Actor then world.ObjectReference.MoveTo(self.Duplicate2Actor, self.Position3) end
		self.t = self.t + 0.1
		return S.Summon
	end
	steps[S.Summon] = function(self)
		local ref = world.ReferenceAlias.GetReference(self.SummonFXManager)
		if ref then world.ObjectReference.Activate(ref, world.Game.GetPlayer()) end
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then world.ObjectReference.PlaceAtMe(actor, self.SummonFX) end
		self.t = self.t + 0.5
		return S.Finish
	end
	steps[S.Finish] = function(self)
		if not self.dupDead then
			local actor = world.ReferenceAlias.GetReference(self)
			if actor then
				world.Actor.SetGhost(actor, false)
				world.Actor.SetActorValue(actor, "Variable06", 0.0)
				world.ObjectReference.Enable(actor, true)
				world.Actor.EvaluatePackage(actor)
				world.Actor.StartCombat(actor, world.Game.GetPlayer())
			end
		end
		self.sinceDup = 0.0
		self.DuplicationUses = self.DuplicationUses + 1
		return S.Idle
	end

	function C:Duplicate()
		if self.dupStage ~= S.Idle then return end -- duplicationOngoing lock
		if world.Quest.GetCurrentStageID(self.dunGeirmundsQST) >= 10 then return end
		self.dupStage = S.Banish
		self.t = 0.0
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

	function C:OnGetUp(akFurniture)
		local actor = world.ReferenceAlias.GetReference(self)
		if actor then world.Actor.SetActorValue(actor, "Variable07", 1.0) end
		if world.Quest.GetCurrentStageID(self.dunGeirmundsQST) >= 10 then return end
		self:Duplicate()
		if not self.InUpdateLoop then self:UpdateLoop() end
	end

	function C:UpdateLoop()
		if self.InUpdateLoop then return end
		self.InUpdateLoop = true
		self.pollT = 0.0
	end

	function C:OnTick()
		split_tick(self)
		while self.dupStage ~= S.Idle and self.t <= 0 do
			self.dupStage = steps[self.dupStage](self)
		end
		if self.InUpdateLoop and self.pollT <= 0 then
			local going = not dead(world.ReferenceAlias.GetReference(self)) and world.Quest.GetCurrentStageID(self.dunGeirmundsQST) < 10
				and world.ObjectReference.GetCurrentLocation(world.Game.GetPlayer()) == self.GeirmundsHallLocation
			if not going then
				self.InUpdateLoop = false
			else
				if self.sinceDup >= 25 then
					self:Duplicate()
				elseif dead(self.Duplicate1Actor) and dead(self.Duplicate2Actor) and self.sinceDup >= 15 then
					self:Duplicate()
				end
				self.pollT = self.pollT + 1.0
			end
		end
	end
end
