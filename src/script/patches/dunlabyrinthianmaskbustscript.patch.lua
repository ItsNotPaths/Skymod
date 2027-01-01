-- pex: onactivate 9452893b
-- Placing or taking the mask played the linked bust's on/off animation and waited for it, with
-- activation blocked, then told the master. Now the Moving state polls that animation;
-- `anim` is the one playing.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.anim = rt.string("")
	C.__vars.TickRate = rt.float(0.1)
	local Moving = rt.state(C, "Moving")

	local function move(self, anim)
		self.anim = anim
		local ref = world.ObjectReference.GetLinkedRef(self)
		if ref then world.ObjectReference.PlayAnimation(ref, anim) end
		self:GotoState("Moving")
		self:OnTick()
	end

	function C:OnActivate(actronaut)
		if not self.placed then
			if world.ObjectReference.GetItemCount(actronaut, self.myMask) < 1 then return world.Message.Show(self.defaultLackTheItemMSG) end
			world.ObjectReference.BlockActivation(self)
			world.ObjectReference.RemoveItem(actronaut, self.myMask, 1)
			self.placed = true
			move(self, "on")
		else
			world.ObjectReference.BlockActivation(self)
			world.ObjectReference.AddItem(actronaut, self.myMask, 1)
			self.placed = false
			move(self, "off")
		end
	end

	function Moving:OnActivate(actronaut) end -- blocked, as before

	function Moving:OnTick()
		local mask = world.ObjectReference.GetLinkedRef(self)
		if mask and world.ObjectReference.IsAnimRunning(mask, self.anim) then return end
		self.anim = ""
		self:GotoState("")
		self:updateMaster()
		world.ObjectReference.BlockActivation(self, false)
	end
end
