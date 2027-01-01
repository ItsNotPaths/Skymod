-- pex: notactivated.onactivate 121d391c
-- Placing the white soul gem on the shrine asked to confirm the swap; button 1 removed the gem
-- from the player, gave the shrine's back, and opened the activated state. OnTick in
-- NotActivated reads the pick. (activated.onactivate only shows ShrineMessage2 and never reads
-- its result, so it stays as transpiled.)
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	local NotActivated = rt.state(C, "NotActivated")

	function NotActivated:OnActivate(TriggerRef)
		if TriggerRef ~= world.Game.GetPlayer() then return end
		self.asking = true
		world.Message.Show(self.ShrineMessage1)
	end

	function NotActivated:OnTick()
		if not self.asking then return end
		local iButton = world.Message.Answer(self.ShrineMessage1)
		if iButton < 0 then return world.Message.Show(self.ShrineMessage1) end
		self.asking = false
		if iButton ~= 1 then return end
		world.ObjectReference.RemoveItem(world.Game.GetPlayer(), world.ReferenceAlias.GetReference(self.WhiteSoulGem), 1, false)
		world.ObjectReference.AddItem(self, world.ReferenceAlias.GetReference(self.WhiteSoulGem), 1, false)
		self:GotoState("activated")
	end
end
