-- pex: fragment_2 df790a11
-- pex: fragment_4 b486d11d
-- Fragment_2 set up the observer after SwapFollowers (2 s dismissal) returned; Fragment_4 shut
-- down the radiant quests after CompleteStoryQuest returned. Both callees now return at once, so
-- the rest of each waits in state "Waiting" for the fact it needs; the state ends when neither is owed.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.observerOwed = rt.bool(false) -- the observer is not set up as the follower yet
	C.__vars.shutdownOwed = rt.bool(false) -- the radiant quests are not shut down yet
	local Waiting = rt.state(C, "Waiting")

	local function central(self) return rt.cast(rt.cast(self, "C01QuestScript").CentralQuest, "CompanionsHousekeepingScript") end

	function C:Fragment_2()
		if self.observerOwed then return end
		if not world.Quest.IsStageDone(self, 20) then world.Quest.SetObjectiveCompleted(self, 10, true) end -- Skjor observed, stage 20 never ran
		local ref = world.ReferenceAlias.GetReference(self.Alias_DungeonMarker)
		if ref then world.ObjectReference.AddToMap(ref) end
		world.ObjectReference.Disable(self.ToggleMarker)
		ref = world.ReferenceAlias.GetReference(self.Alias_MacGuffin)
		if ref then world.ObjectReference.SetNoFavorAllowed(ref, true) end
		local actor = world.ReferenceAlias.GetReference(self.Alias_Observer)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self.observerOwed = true
		self:GotoState("Waiting")
		rt.call(central(self), "SwapFollowers")
		self:OnTick()
	end

	function C:Fragment_4()
		if self.shutdownOwed then return end
		local c00, observer = central(self), world.ReferenceAlias.GetReference(self.Alias_Observer)
		rt.call(rt.cast(self.FragmentTracking, "CompanionsBladeFragmentTracking"), "ReturnFragment", world.ReferenceAlias.GetReference(self.Alias_MacGuffin))
		world.ObjectReference.RemoveItem(world.Game.GetPlayer(), world.ReferenceAlias.GetReference(self.Alias_MacGuffin), 1)
		if observer then world.Actor.SetPlayerTeammate(observer, false, false) end
		rt.call(c00, "CleanupFollowerState")
		rt.call(c00, "UnShutup", observer)
		world.ReferenceAlias.Clear(c00.CurrentFollower)
		rt.call(self.Alias_Observer, "TryToAddToFaction", self.IsGuardFaction)
		self.shutdownOwed = true
		self:GotoState("Waiting")
		rt.call(c00, "CompleteStoryQuest", rt.cast(self, "C01QuestScript"))
		self:OnTick()
	end

	function Waiting:OnTick()
		local c00 = central(self)
		if self.observerOwed and rt.call(c00.FollowerScript, "GetState") ~= "Dismissing" then
			self.observerOwed = false
			local observer = world.ReferenceAlias.GetReference(self.Alias_Observer)
			rt.call(c00, "Shutup", observer)
			world.ReferenceAlias.ForceRefTo(c00.CurrentFollower, world.ReferenceAlias.GetReference(self.Alias_Observer))
			rt.call(self.Alias_Observer, "TryToRemoveFromFaction", self.IsGuardFaction)
			world.Quest.SetObjectiveCompleted(self, 20, true)
			world.Quest.SetObjectiveDisplayed(self, 30, true)
		end
		if self.shutdownOwed and not c00.endingStory then
			self.shutdownOwed = false
			rt.call(c00, "ShutDownRadiantQuests")
		end
		if not self.observerOwed and not self.shutdownOwed then self:GotoState("") end
	end
end
