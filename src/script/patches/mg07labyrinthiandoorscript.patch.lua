-- pex: waiting.onactivate 169bcd35
-- With the keystone, the door took it, played Insert, waited for "Done" and delayAfterInsert, then
-- hid itself and opened the real door for the player. Now the event starts a timer and OnTick in
-- inactive finishes; `opener` is who inserted the stone.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.opener = rt.form("ObjectReference")
	C.__vars.open_t = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)
	local Waiting, Inactive = rt.state(C, "waiting"), rt.state(C, "inactive")

	function Waiting:OnActivate(actronaut)
		local player = world.Game.GetPlayer()
		if actronaut ~= player or not world.Quest.IsStageDone(self.MG07, 10) or world.ObjectReference.GetItemCount(player, self.MG07Keystone) < 1 then
			return world.Message.Show(self.dunLabyrinthianDenialMSG)
		end
		self:GotoState("inactive")
		world.ObjectReference.RemoveItem(player, self.MG07Keystone, world.ObjectReference.GetItemCount(player, self.MG07Keystone))
		self.opener = actronaut
		world.Form.RegisterForAnimationEvent(self, self, "Done")
		world.ObjectReference.PlayAnimation(self, "Insert")
	end

	function Inactive:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Done" or not self.opener or self.open_t ~= nil then return end
		self.open_t = self.delayAfterInsert
	end

	function Inactive:OnTick()
		if self.open_t == nil or self.open_t > 0 then return end
		self.open_t = nil
		world.ObjectReference.Disable(self)
		world.ObjectReference.Activate(self.myDoor, self.opener)
		self.opener = nil
	end
end
