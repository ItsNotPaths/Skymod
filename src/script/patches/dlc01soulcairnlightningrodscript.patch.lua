-- pex: waiting.onactivate 1866598b
-- Placing a gem asked which one to sacrifice, then picked the actual gem (the loop below) and
-- queued the strike chain, already split into W1..W5 on this class's own OnTick. The event now
-- asks first; OnTick reads the pick, runs the same pick-a-gem loop, then arms the W1 wait exactly
-- as the split expects (`waiting.onactivate.at` is already W1's default, so it is left alone).
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local Waiting = rt.state(C, "Waiting")
	C.__vars.asking = rt.bool(false)
	C.__vars.actronaut = rt.form("Actor")

	function Waiting:OnActivate(actronaut)
		if self.asking or self.vars["waiting.onactivate.t"] ~= nil then return end -- a call while it waits is dropped
		if world.ObjectReference.GetItemCount(actronaut, self.DLC01SoulcairnLRodGemList) < 1 then
			return world.Message.Show(self.defaultLackTheItemMSG)
		end
		self.actronaut = actronaut
		self.asking = true
		world.Message.Show(self.promptMSG)
	end

	function Waiting:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.promptMSG)
		if choice < 0 then return world.Message.Show(self.promptMSG) end
		self.asking = false
		if choice == 1 then return end -- cancelled
		local actronaut, list = self.actronaut, self.DLC01SoulcairnLRodGemList
		self:GotoState("done")
		local i = choice
		while i == 0 and world.ObjectReference.GetItemCount(actronaut, world.FormList.GetAt(list, i)) > 0 do
			i = i + 1
		end
		local gem = world.FormList.GetAt(list, i)
		world.ObjectReference.RemoveItem(actronaut, gem, 1, false, nil)
		local gemToSacrifice = world.ObjectReference.PlaceAtMe(self, gem, 1, false, false)
		if gemToSacrifice then world.ObjectReference.BlockActivation(gemToSacrifice, true) end
		world.ObjectReference.BlockActivation(self, true)
		if gemToSacrifice then world.ObjectReference.SetMotionType(gemToSacrifice, self.Motion_Keyframed, true) end
		self.vars["waiting.onactivate.gemtosacrifice"] = gemToSacrifice
		self.vars["waiting.onactivate.strikesource"] = nil
		self.vars["waiting.onactivate.t"] = 1.5
	end
end
