-- pex: onactivate 3987572e
-- Placing or taking the mask played the bust's on/off animation and waited for it, activation
-- blocked. Now a Busy state polls the bust's animation and unblocks when it ends.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.anim = rt.string("") -- the bust animation playing
	C.__vars.TickRate = rt.float(0.1)
	local Busy = rt.state(C, "Busy")

	local function play(self, name)
		self.anim = name
		self:GotoState("Busy")
		world.ObjectReference.PlayAnimation(self.myBustActivator, name)
	end

	function C:OnActivate(actronaut)
		if not self.placed then
			if world.ObjectReference.GetItemCount(actronaut, self.ArmorDragonPriestMaskUltraHelmet) < 1 then
				return world.Message.Show(self.defaultLackTheItemMSG)
			end
			world.ObjectReference.BlockActivation(self)
			world.ObjectReference.RemoveItem(actronaut, self.ArmorDragonPriestMaskUltraHelmet, 1)
			self.placed = true
			play(self, "on")
		else
			world.ObjectReference.BlockActivation(self)
			world.ObjectReference.AddItem(actronaut, self.ArmorDragonPriestMaskUltraHelmet, 1)
			self.placed = false
			play(self, "off")
		end
	end

	function Busy:OnActivate(actronaut) end -- a run happens once

	function Busy:OnTick()
		if world.ObjectReference.IsAnimRunning(self.myBustActivator, self.anim) then return end
		self.anim = ""
		world.ObjectReference.BlockActivation(self, false)
		self:GotoState("")
	end
end
