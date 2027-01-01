-- pex: fragment_15 ce5e1980
-- pex: fragment_7 46344569
-- Both fragments went on with the questgiver after SwapFollowers (2 s dismissal) returned. That
-- call now returns at once, so the rest waits in state "Swapping" until the dismissal is over.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.acceptOwed = rt.bool(false)   -- the questgiver's quest is still to be accepted
	C.__vars.factionsOwed = rt.bool(false) -- the questgiver still has the guard and follower factions
	local Swapping = rt.state(C, "Swapping")

	local function cr13(self) return rt.cast(self, "CR13QuestScript") end
	local function parent(self) return rt.cast(cr13(self).ParentQuest, "CompanionsHousekeepingScript") end

	local function accept(self)
		rt.call(parent(self), "AcceptRadiantQuest", world.ReferenceAlias.GetReference(self.Alias_Questgiver), true)
		cr13(self).IsAccepted = true
	end

	function C:Fragment_7()
		if self:GetState() == "Swapping" then return end
		world.Quest.SetObjectiveDisplayed(self, 10, true)
		local actor = world.ReferenceAlias.GetReference(self.Alias_Questgiver)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self.acceptOwed = true
		self.factionsOwed = true
		self:GotoState("Swapping")
		rt.call(parent(self), "SwapFollowers")
		self:OnTick()
	end

	function C:Fragment_15()
		-- the objective update runs even if Fragment_7's dismissal is still in flight
		if world.Quest.IsObjectiveDisplayed(self, 10) then world.Quest.SetObjectiveCompleted(self, 10) end
		world.Quest.SetObjectiveDisplayed(self, 15)
		if self:GetState() == "Swapping" then return end
		if world.Quest.IsStageDone(self, 10) then
			if not cr13(self).IsAccepted then accept(self) end
			return
		end
		local actor = world.ReferenceAlias.GetReference(self.Alias_Questgiver)
		if actor then world.Actor.SetPlayerTeammate(actor, true, false) end
		self.acceptOwed = not cr13(self).IsAccepted
		self:GotoState("Swapping")
		rt.call(parent(self), "SwapFollowers")
		self:OnTick()
	end

	function Swapping:OnTick()
		if rt.call(parent(self).FollowerScript, "GetState") == "Dismissing" then return end
		self:GotoState("")
		local giver = world.ReferenceAlias.GetReference(self.Alias_Questgiver)
		if self.factionsOwed then
			self.factionsOwed = false
			if giver then
				world.Actor.RemoveFromFaction(giver, self.IsGuardFaction)
				world.Actor.RemoveFromFaction(giver, self.PotentialFollowerFaction)
			end
		end
		if giver then world.Actor.EvaluatePackage(giver) end
		if self.acceptOwed then
			self.acceptOwed = false
			accept(self)
		end
	end
end
