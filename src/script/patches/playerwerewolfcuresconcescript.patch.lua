-- pex: waiting.onactivate e8bc7354
-- With the witch's head in hand the sconce asked to cure lycanthropy; button 0 removed the head,
-- disabled the wolf spirit and moved to state done. OnTick in Waiting reads the pick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	local Waiting = rt.state(C, "Waiting")

	function Waiting:OnActivate(akActivator)
		if world.Quest.IsRunning(self.CR13) or world.Quest.IsRunning(self.C06) then return end
		if akActivator ~= world.Game.GetPlayer() then return end
		if not rt.get(self.C00, "PlayerHasBeastBlood") then return end
		if world.ObjectReference.GetItemCount(world.Game.GetPlayer(), self.WitchHead) <= 0 then return end
		self.asking = true
		world.Message.Show(self.CureMessage)
	end

	function Waiting:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.CureMessage)
		if choice < 0 then return world.Message.Show(self.CureMessage) end
		self.asking = false
		if choice ~= 0 then return end
		self:GotoState("done")
		world.ObjectReference.RemoveItem(world.Game.GetPlayer(), self.WitchHead, 1, false)
		rt.call(self.WolfSpirit, "TryToEnable")
	end
end
