-- pex: onactivate b5462dbd
-- Offering the apple read the pick from Show at once. The event now asks; OnTick reads the answer
-- and takes the apple.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	local function player() return world.Game.GetPlayer() end

	function C:OnActivate(akActionRef)
		if akActionRef ~= player() then return end
		if world.Quest.GetCurrentStageID(world.Alias.GetOwningQuest(self)) >= 15 then return end
		self.asking = true
		world.Message.Show(self.CWMission08FeedCowMsg)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.CWMission08FeedCowMsg)
		if choice < 0 then return world.Message.Show(self.CWMission08FeedCowMsg) end
		self.asking = false
		if choice ~= 1 then return end
		world.ObjectReference.RemoveItem(player(), self.Apple01, 1, false, nil)
		world.Quest.SetCurrentStageID(world.Alias.GetOwningQuest(self), 15)
		world.Alias.RegisterForUpdate(self, 3)
	end
end
