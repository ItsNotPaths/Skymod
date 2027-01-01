-- pex: processingredients 41b5e935
-- ProcessIngredients put each ingredient the player had into the bowl, one after another, each
-- waiting for the bowl's Trigger0N animation. Now OnTick in Busy polls that animation;
-- `placing` is the ingredient going in (1..3), 0 when none.
local rt = require('skymod.rt')
local world = require('skymod.world')

local INGREDIENTS = {
	{ "BoneMealPlaced", "DLC1VQ04IngredBoneMeal" },
	{ "VoidSaltsPlaced", "DLC1VQ04IngredVoidSalt" },
	{ "SoulGemsPlaced", "DLC1VQ04IngredSoulGemShard" },
}

return function(C)
	C.__vars.placing = rt.int(0)
	C.__vars.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "Busy")

	-- the next ingredient after `from` that the player can put in; false when none is left
	local function place_next(self, from)
		local player = world.Game.GetPlayer()
		for n = from + 1, 3 do
			local placed, item = INGREDIENTS[n][1], INGREDIENTS[n][2]
			if not self[placed] and world.ObjectReference.GetItemCount(player, self[item]) > 0 then
				self[placed] = true
				world.ObjectReference.RemoveItem(player, self[item], 1)
				self.placing = n
				world.ObjectReference.PlayAnimation(self.DLC1VQ04BloodBowlFurniture, "Trigger0" .. n)
				return true
			end
		end
		return false
	end

	local function finish(self)
		self.placing = 0
		if self.BoneMealPlaced and self.VoidSaltsPlaced and self.SoulGemsPlaced then
			world.Quest.SetCurrentStageID(self.DLC1VQ04, self.Stage)
			world.ObjectReference.Disable(self)
		end
		self:GotoState("waiting")
	end

	function C:ProcessIngredients()
		if not place_next(self, 0) then finish(self) end
	end

	function Busy:OnTick()
		local n = self.placing
		if n == 0 or world.ObjectReference.IsAnimRunning(self.DLC1VQ04BloodBowlFurniture, "Trigger0" .. n) then return end
		if not place_next(self, n) then finish(self) end
	end
end
