-- pex: off.onactivate 4c5d5b3e
-- pex: on.onactivate 3c1055b9
-- The dynamo played its on or off animation and waited for doneEvent in the busy state; the event
-- now finishes the switch. `switching_on` says which way.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.switching_on = rt.bool(false)
	local Off, On, Busy = rt.state(C, "off"), rt.state(C, "on"), rt.state(C, "busy")

	function Off:OnActivate(akActivator)
		self:GotoState("busy")
		if akActivator ~= world.Game.GetPlayer() or self.alreadyTriggered then return self:GotoState("off") end
		if world.ObjectReference.GetItemCount(akActivator, self.requiredItem) < 1 then
			world.Message.Show(self.itemNeededMessage)
			return self:GotoState("off")
		end
		world.ObjectReference.RemoveItem(akActivator, self.requiredItem, 1, true)
		self.switching_on = true
		world.Form.RegisterForAnimationEvent(self, self, self.doneEvent)
		world.ObjectReference.PlayAnimation(self, self.onAnim)
	end

	function On:OnActivate(akActivator)
		self:GotoState("busy")
		if self.itemIsNotRemovable then return self:GotoState("on") end
		world.ObjectReference.AddItem(akActivator, self.requiredItem, 1, true)
		self.switching_on = false
		world.Form.RegisterForAnimationEvent(self, self, self.doneEvent)
		world.ObjectReference.PlayAnimation(self, self.offAnim)
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= self.doneEvent then return end
		if self.switching_on then
			world.ObjectReference.Activate(self, self, true)
			self.isOn = true
			if self.itemIsNotRemovable then world.ObjectReference.SetDestroyed(self, true) end
			self.alreadyTriggered = true
			self:GotoState("on")
		else
			self.isOn = false
			self:GotoState("off")
			world.ObjectReference.SetDestroyed(self, true)
		end
	end
end
