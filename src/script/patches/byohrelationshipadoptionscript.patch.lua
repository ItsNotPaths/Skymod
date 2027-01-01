-- pex: dirtymovefamily 0e796505 ab049512
-- pex: movefamily ae763481 650e9c58
-- pex: playerlocationchanged 0555d8bd e712944e
-- MoveFamily and DirtyMoveFamily each polled the Scheduler quest with Utility.Wait(0.5), then
-- retried SetStage(0) up to 10 times the same way. Both waits are now stages walked by OnTick in
-- one shared "Moving" state; each keeps its own stage field, so the two runs never block one
-- another. PlayerLocationChanged's welcome-home half used to run right after MoveFamily returned;
-- it now waits for the move to finish and keeps the two locations in fields.
local rt = require('skymod.rt')
local world = require('skymod.world')

local Move = rt.sequence("Idle", "Stopping", "Starting", "Retrying")
local Dirty = rt.sequence("Idle", "AwaitStop", "Starting", "Retrying")

local function T(s) world.Debug.Trace("adoption: " .. s) end
local function player() return world.Game.GetPlayer() end

return function(C)
	local split_tick = C.__fn.ontick -- this class's S6 split waits; an OnTick here must run them
	C.__vars.move = Move.Idle
	C.__vars.moveClock = rt.timer(0.0)
	C.__vars.moveFailCount = rt.int(0)
	C.__vars.dirtyMove = Dirty.Idle
	C.__vars.dirtyClock = rt.timer(0.0)
	C.__vars.dirtyFailCount = rt.int(0)
	C.__vars.welcomePending = rt.bool(false)
	C.__vars.welcomeNewLoc = rt.form("Location")
	C.__vars.welcomeOldLoc = rt.form("Location")
	C.__vars.TickRate = rt.float(0.1)

	local function away(actor) return world.ObjectReference.GetCurrentLocation(actor) ~= world.ObjectReference.GetCurrentLocation(player()) end

	local function child_of(loc, parent) return loc ~= nil and world.Location.IsChild(loc, parent) end

	local function evaluate(self, ...)
		for _, name in ipairs({ ... }) do
			local alias = self[name]
			if alias then rt.call(alias, "TryToEvaluatePackage") end
		end
	end

	-- the two "move everyone" passes MoveFamily makes differ only in which EvaluatePackage calls run
	local function moveEveryone(self, first)
		local home = self.newHomeRef
		local spouse = world.ReferenceAlias.GetReference(self.Spouse)
		if spouse ~= nil and not world.Actor.IsDead(spouse) then
			if not (world.Actor.IsInFaction(spouse, self.CurrentFollowerFaction) or not away(spouse)) then world.ObjectReference.MoveTo(spouse, home) end
			if first then
				world.Actor.EvaluatePackage(spouse)
				self.AllowSpouseToMove = true
				rt.call(rt.cast(self.RelationshipMarriageFIN, "relationshipmarriagespousehousescript"), "MoveSpouseAdoption", spouse, self.newHome)
				self.AllowSpouseToMove = false
			end
		end
		local c1, c2 = world.ReferenceAlias.GetReference(self.Child1), world.ReferenceAlias.GetReference(self.Child2)
		if c1 ~= nil and away(c1) then
			world.ObjectReference.MoveTo(c1, home)
			if first then world.Actor.EvaluatePackage(c1) end
		end
		if c2 ~= nil and away(c2) then
			world.ObjectReference.MoveTo(c2, home)
			if first then world.Actor.EvaluatePackage(c2) end
		end
		local pet, critter = world.ReferenceAlias.GetReference(self.FamilyPet), world.ReferenceAlias.GetReference(self.FamilyCritter)
		if pet ~= nil and not world.Actor.IsInFaction(pet, self.CurrentFollowerFaction) and not world.ObjectReference.Is3DLoaded(pet) then
			world.ObjectReference.MoveTo(pet, home)
			world.Actor.EvaluatePackage(pet)
		end
		if critter ~= nil then
			world.ObjectReference.MoveTo(critter, home)
			world.Actor.EvaluatePackage(critter)
		end
	end

	local function settle(self, child)
		self.OrderToConfirm = 1.0
		self:IssueOrderWithDuration(child, 1)
	end

	-- both runs' tail: newly-adopted children get a Forcegreet and sandbox at home
	local function forcegreet(self, c1, c2)
		local new1, new2 = self.child1NewlyAdopted, self.child2NewlyAdopted
		if not (new1 or new2) then return end
		self:ReadyForcegreetEvent()
		self.child1NewlyAdopted, self.child2NewlyAdopted = false, false
		if new1 then settle(self, c1) end
		if new2 then settle(self, c2) end
	end

	local function welcomeHome(self, newLoc, oldLoc)
		local house, ext = world.LocationAlias.GetLocation(self.CurrentHomeHouse), world.LocationAlias.GetLocation(self.CurrentHomeExterior)
		if (newLoc == house or newLoc == ext) and oldLoc ~= house and oldLoc ~= ext then
			if world.Utility.GetCurrentGameTime() - self.playerLastSeen > self.WelcomeHomeDelay then
				if self.GiftStoredValueChild1 > 0 then
					local actor = world.ReferenceAlias.GetReference(self.Child1)
					if actor then world.ObjectReference.AddItem(actor, self.Gold001, self.GiftStoredValueChild1) end
					self.GiftStoredValueChild1 = 0
				end
				if self.GiftStoredValueChild2 > 0 then
					local actor = world.ReferenceAlias.GetReference(self.Child2)
					if actor then world.ObjectReference.AddItem(actor, self.Gold001, self.GiftStoredValueChild2) end
					self.GiftStoredValueChild2 = 0
				end
				self:ReadyForcegreetEvent()
			end
			self.playerLastSeen = world.Utility.GetCurrentGameTime()
		end
	end

	-- leave the shared ticking state once neither run is under way; release PlayerLocationChanged's
	-- deferred welcome-home check
	local function exitIfDone(self)
		if self.move ~= Move.Idle or self.dirtyMove ~= Dirty.Idle then return end
		self:GotoState("")
		if self.welcomePending then
			self.welcomePending = false
			welcomeHome(self, self.welcomeNewLoc, self.welcomeOldLoc)
		end
	end

	local function succeed(self)
		world.LocationAlias.ForceLocationTo(self.CurrentHomeHouse, world.LocationAlias.GetLocation(self.SchedulerCurrentHomeHouse))
		world.LocationAlias.ForceLocationTo(self.CurrentHomeExterior, world.LocationAlias.GetLocation(self.SchedulerCurrentHomeExterior))
		local c1, c2 = world.ReferenceAlias.GetReference(self.Child1), world.ReferenceAlias.GetReference(self.Child2)
		if c1 then world.Actor.SetActorValue(c1, "Variable06", 0) end
		if c2 ~= nil then world.Actor.SetActorValue(c2, "Variable06", 0) end
		self.MovingTogglePackageOn = false
		evaluate(self, "Spouse", "Child1", "Child2", "FamilyPet", "FamilyCritter")
		if not self.initialMoveDone then
			self.initialMoveDone = true
			rt.call(rt.cast(self.BYOHRelationshipAdoptionScheduler, "byohrelationshipadoptionsc"), "OnUpdateGameTime")
		end
		self.moveQueued = false
		self.currentHome = self.newHome
		self.schedulerHasFailed = false
		forcegreet(self, c1, c2)
		T("move completed, home " .. tostring(self.currentHome))
		self.move = Move.Idle
		exitIfDone(self)
	end

	local function fail(self)
		T("THE ADOPTION SCHEDULER HAS FAILED TO START (before: " .. tostring(self.schedulerHasFailed) .. ")")
		if not self.schedulerHasFailed then
			self.schedulerHasFailed = true
			self:QueueMoveFamily(self.currentHome, true)
			self.move = Move.Idle
			exitIfDone(self)
			self:MoveFamily() -- a fresh run back to the old home
		else
			self:QueueMoveFamily(-1, false)
			self.move = Move.Idle
			exitIfDone(self)
		end
	end

	local function dirtySucceed(self)
		local spouse = world.ReferenceAlias.GetReference(self.Spouse)
		if spouse ~= nil and not world.Actor.IsDead(spouse) then
			self.AllowSpouseToMove = true
			rt.call(rt.cast(self.RelationshipMarriageFIN, "relationshipmarriagespousehousescript"), "MoveSpouseAdoption", spouse, self.newHome)
			self.AllowSpouseToMove = false
		end
		world.LocationAlias.ForceLocationTo(self.CurrentHomeHouse, world.LocationAlias.GetLocation(self.SchedulerCurrentHomeHouse))
		world.LocationAlias.ForceLocationTo(self.CurrentHomeExterior, world.LocationAlias.GetLocation(self.SchedulerCurrentHomeExterior))
		local c1, c2 = world.ReferenceAlias.GetReference(self.Child1), world.ReferenceAlias.GetReference(self.Child2)
		if c1 then world.Actor.SetActorValue(c1, "Variable06", 0) end
		if c2 ~= nil then world.Actor.SetActorValue(c2, "Variable06", 0) end
		self.MovingTogglePackageOn = false
		evaluate(self, "Spouse", "Child1", "Child2", "FamilyPet")
		self.currentHome = self.newHome
		self.schedulerHasFailed = false
		forcegreet(self, c1, c2)
		T("dirty move completed, home " .. tostring(self.currentHome))
		self.dirtyMove = Dirty.Idle
		exitIfDone(self)
	end

	local function dirtyFail(self)
		T("DIRTY: THE ADOPTION SCHEDULER HAS FAILED TO START (before: " .. tostring(self.schedulerHasFailed) .. ")")
		if not self.schedulerHasFailed then
			self.schedulerHasFailed = true
			self:QueueMoveFamily(self.currentHome, true)
			self.dirtyMove = Dirty.Idle
			exitIfDone(self)
			self:MoveFamily() -- the Papyrus original hands off to MoveFamily here, not to itself
		else
			self:QueueMoveFamily(-1, false)
			self.dirtyMove = Dirty.Idle
			exitIfDone(self)
		end
	end

	function C:MoveFamily()
		if self.move ~= Move.Idle then
			T("MoveFamily dropped: a move is under way")
			return
		end
		self.MovingTogglePackageOn = true
		if world.Quest.IsRunning(self.BYOHRelationshipAdoptionNewAdoptionHandler) then
			world.Quest.Stop(self.BYOHRelationshipAdoptionNewAdoptionHandler)
		end
		self:QuashCritterEvents()
		moveEveryone(self, true)
		world.Quest.Stop(self.BYOHRelationshipAdoptionScheduler)
		self:GotoState("Moving")
		self.move = Move.Stopping
		self:OnTick() -- the poll checked at once, as the while did
	end

	function C:DirtyMoveFamily()
		if self.dirtyMove ~= Dirty.Idle then
			T("DirtyMoveFamily dropped: a dirty move is under way")
			return
		end
		self.MovingTogglePackageOn = true
		local spouse = world.ReferenceAlias.GetReference(self.Spouse)
		if spouse ~= nil then world.Actor.EvaluatePackage(spouse) end
		rt.call(self.Child1, "TryToEvaluatePackage")
		local c2 = world.ReferenceAlias.GetReference(self.Child2)
		if c2 ~= nil then world.Actor.EvaluatePackage(c2) end
		local pet = world.ReferenceAlias.GetReference(self.FamilyPet)
		if pet ~= nil then world.Actor.EvaluatePackage(pet) end
		if world.Quest.IsRunning(self.BYOHRelationshipAdoptionNewAdoptionHandler) then
			world.Quest.Stop(self.BYOHRelationshipAdoptionNewAdoptionHandler)
		end
		world.Quest.Stop(self.BYOHRelationshipAdoptionScheduler)
		self:GotoState("Moving")
		self.dirtyMove = Dirty.AwaitStop
		self:OnTick()
	end

	local Moving = rt.state(C, "Moving")
	function Moving:OnTick()
		if split_tick then split_tick(self) end
		local sched = self.BYOHRelationshipAdoptionScheduler

		if self.moveClock <= 0 and self.move ~= Move.Idle then
			if self.move == Move.Stopping then
				if world.Quest.IsRunning(sched) then
					self.moveClock = 0.5
				else
					moveEveryone(self, false)
					self.moveFailCount = 0
					world.Quest.SetCurrentStageID(sched, 0)
					self.move = Move.Starting
				end
			elseif self.move == Move.Retrying then
				rt.call(self.Child1, "TryToMoveTo", self.newHomeRef)
				world.Quest.SetCurrentStageID(sched, 0)
				self.move = Move.Starting
			end
			if self.move == Move.Starting then
				if not world.Quest.IsRunning(sched) and self.moveFailCount < 10 then
					self.moveFailCount = self.moveFailCount + 1
					self.moveClock = 0.5
					self.move = Move.Retrying
				elseif not world.Quest.IsRunning(sched) then
					fail(self)
				else
					succeed(self)
				end
			end
		end

		if self.dirtyClock <= 0 and self.dirtyMove ~= Dirty.Idle then
			if self.dirtyMove == Dirty.AwaitStop then
				if world.Quest.IsRunning(sched) then
					self.dirtyClock = 0.5
				else
					local c1, c2 = world.ReferenceAlias.GetReference(self.Child1), world.ReferenceAlias.GetReference(self.Child2)
					local at = c1 and world.ObjectReference.GetCurrentLocation(c1)
					if at ~= self:TranslateHouseIntToInteriorLoc(self.newHome) then
						if c2 then self:SwapChildren() elseif c1 then world.ObjectReference.MoveTo(c1, self.newHomeRef) end
					end
					self.dirtyFailCount = 0
					world.Quest.SetCurrentStageID(sched, 0)
					self.dirtyMove = Dirty.Starting
				end
			elseif self.dirtyMove == Dirty.Retrying then
				world.Quest.SetCurrentStageID(sched, 0)
				self.dirtyMove = Dirty.Starting
			end
			if self.dirtyMove == Dirty.Starting then
				if not world.Quest.IsRunning(sched) and self.dirtyFailCount < 10 then
					self.dirtyFailCount = self.dirtyFailCount + 1
					self.dirtyClock = 0.5
					self.dirtyMove = Dirty.Retrying
				elseif not world.Quest.IsRunning(sched) then
					dirtyFail(self)
				else
					dirtySucceed(self)
				end
			end
		end
	end

	-- Converted body up to the move; the welcome-home half runs now, or after the move it started.
	function C:PlayerLocationChanged(newLoc, oldLoc)
		local cwHandler, cw = self.BYOHRelationshipAdoptionCWSiegeHandler, self.CWSiege
		local ext = world.LocationAlias.GetLocation(self.CurrentHomeExterior)
		if not world.Quest.IsRunning(cwHandler) and world.Quest.IsRunning(cw) and world.Quest.GetCurrentStageID(cw) > 0 and ext ~= nil
			and world.LocationAlias.GetLocation(self.CWSiegeCity) == ext then
			world.Quest.SetCurrentStageID(cwHandler, 0)
		end
		if world.Quest.IsRunning(cwHandler) and not world.Quest.IsRunning(cw) then world.Quest.Stop(cwHandler) end

		if self.moveQueued and self:FamilyAwayFrom(newLoc, oldLoc) then
			self:MoveFamily()
			if self.move ~= Move.Idle then -- a move already under way also owes the welcome-home check
				self.welcomePending, self.welcomeNewLoc, self.welcomeOldLoc = true, newLoc, oldLoc
				T("PlayerLocationChanged: welcome-home check waits for the move")
				return
			end
		end
		welcomeHome(self, newLoc, oldLoc)
	end

	-- the three nested tests PlayerLocationChanged makes before it moves the family
	function C:FamilyAwayFrom(newLoc, oldLoc)
		local c1, c2, sp = world.ReferenceAlias.GetReference(self.Child1), world.ReferenceAlias.GetReference(self.Child2), world.ReferenceAlias.GetReference(self.Spouse)
		local spouseFree = sp == nil or world.Actor.IsInFaction(sp, self.CurrentFollowerFaction)
		local function each(test)
			return (c1 == nil or test(c1)) and (spouseFree or test(sp)) and (c2 == nil or test(c2))
		end
		if not each(function(a) return newLoc ~= world.ObjectReference.GetCurrentLocation(a) end) then return false end
		if not each(function(a) return not child_of(world.ObjectReference.GetCurrentLocation(a), newLoc) end) then return false end
		return (newLoc == self:TranslateHouseIntToLoc(self.newHome) and not child_of(newLoc, oldLoc))
			or each(function(a) return not child_of(newLoc, world.ObjectReference.GetCurrentLocation(a)) end)
	end
end
