-- pex: waiting.onactivate fd848e5f
-- Placing a relic hand or foot on the altar asked which one; the pick removed it from the player
-- and set its flag. All four flags set plays the pulldown animation and unlocks the cairn door.
-- OnTick in waiting reads the pick; `player` is carried from OnActivate.
local rt = require('skymod.rt')
local world = require('skymod.world')

local RELICS = {
	[0] = { item = "ReliqLH", flag = "lh" },
	[1] = { item = "ReliqRH", flag = "rh" },
	[2] = { item = "ReliqLF", flag = "lf" },
	[3] = { item = "ReliqRF", flag = "rf" },
}

return function(C)
	C.__vars.asking = rt.bool(false)
	C.__vars.player = rt.form("ObjectReference")
	local Waiting = rt.state(C, "waiting")

	function Waiting:OnActivate(actronaut)
		self.player = world.Game.GetPlayer()
		if actronaut ~= self.player then return end
		self.asking = true
		world.Message.Show(self.AltarMsg)
	end

	function Waiting:OnTick()
		if not self.asking then return end
		local input = world.Message.Answer(self.AltarMsg)
		if input < 0 then return world.Message.Show(self.AltarMsg) end
		self.asking = false
		local r = RELICS[input]
		if r then
			world.ObjectReference.RemoveItem(self.player, self[r.item], 1, false)
			self[r.flag] = true
		end
		if self.lh and self.rh and self.lf and self.rf then
			world.ObjectReference.PlayAnimation(self, "pulldown")
			world.Game.ShakeController(0.1, 0.1, 0.75)
			world.ObjectReference.Lock(self.CairnDoor, false, false)
		end
	end
end
