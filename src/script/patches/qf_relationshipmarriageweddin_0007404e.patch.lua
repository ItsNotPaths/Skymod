-- pex: fragment_0 b44fd317
-- pex: fragment_3 0936904c
-- Both fragments went on once DismissFollower (2 s parting line) returned: Fragment_0 moved the
-- wedding party into place, Fragment_3 started the FIN quest. Each rest now waits in OnTick, beside
-- the split Fragment_17 tick, until DialogueFollower leaves "Dismissing".
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.positionsOwed = rt.bool(false) -- the wedding party is not in place yet
	C.__vars.finOwed = rt.bool(false)       -- the FIN quest is not started yet
	local split_tick = C.__fn.ontick

	local function dismiss_love_interest(self, iMessage)
		local lover = world.ReferenceAlias.GetReference(self.Alias_LoveInterest)
		if lover and world.Actor.IsInFaction(lover, self.CurrentFollowerFaction) then
			rt.call(self.DialogueFollower, "DismissFollower", iMessage)
		end
	end

	function C:Fragment_0()
		world.Quest.SetObjectiveDisplayed(self.RelationshipMarriage, 20, true, true)
		self.positionsOwed = true
		dismiss_love_interest(self, 1)
		self:OnTick()
	end

	function C:Fragment_3()
		local lover = world.ReferenceAlias.GetReference(self.Alias_LoveInterest)
		local player = world.Game.GetPlayer()
		world.Game.AddAchievement(33)
		world.Quest.SetCurrentStageID(self.RelationshipMarriage, 100)
		if lover then
			world.Actor.RemoveFromFaction(lover, self.RelationshipCourtingFaction)
			world.Actor.RemoveFromFaction(lover, self.PotentialHireling)
			world.Actor.SetRelationshipRank(lover, player, 4)
			rt.call(lover, "AddToFaction", self.PlayerFaction)
			rt.call(lover, "AddToFaction", self.PlayerMarriedFaction)
		end
		rt.call(player, "AddToFaction", self.PlayerMarriedFaction)
		world.ObjectReference.AddItem(player, self.MarriageRingBondsofMatrimony, 1)
		if lover then world.ObjectReference.AddItem(lover, self.MarriageRingBondsofMatrimony, 1) end
		world.Form.UnregisterForUpdate(rt.cast(self, "RelationshipMarriageWeddingScript"))
		self.finOwed = true
		dismiss_love_interest(self, 0)
		self:OnTick()
	end

	local places = { { "TemplePriest", "PriestMarker" }, { "LoveInterest", "LoveInterestMarker" },
		{ "LoverWitness01", "LoveInterestWitnessMarker01" }, { "LoverWitness02", "LoveInterestWitnessMarker02" },
		{ "LoverWitness03", "LoveInterestWitnessMarker03" }, { "PlayerWitness01", "PlayerWitnessMarker01" },
		{ "PlayerWitness02", "PlayerWitnessMarker02" }, { "PlayerWitness03", "PlayerWitnessMarker03" } }

	local function take_places(self)
		for _, p in ipairs(places) do
			local alias = self["Alias_" .. p[1]]
			local guest = world.ReferenceAlias.GetReference(alias)
			if guest and not rt.call(guest, "IsInLocation", self.RiftenTempleofMaraLocation) then
				rt.call(alias, "TryToMoveTo", self[p[2]])
			end
		end
		rt.call(self.Alias_TemplePriest, "TryToEvaluatePackage")
		rt.call(self.Alias_Briehl, "TryToEvaluatePackage")
		rt.call(self.Alias_Dinya, "TryToEvaluatePackage")
		if world.Quest.GetCurrentStageID(self) < 100 then world.Scene.Start(self.WeddingScene) end
	end

	local function start_fin(self)
		local lover = world.ReferenceAlias.GetReference(self.Alias_LoveInterest)
		world.Keyword.SendStoryEvent(self.RelationshipMarriageFIN, nil, lover)
		if lover then world.Actor.EvaluatePackage(lover) end
		world.Quest.SetCurrentStageID(self, 500)
	end

	function C:OnTick()
		split_tick(self)
		if not (self.positionsOwed or self.finOwed) then return end
		if rt.call(self.DialogueFollower, "GetState") == "Dismissing" then return end
		if self.positionsOwed then
			self.positionsOwed = false
			take_places(self)
		end
		if self.finOwed then
			self.finOwed = false
			start_fin(self)
		end
	end
end
