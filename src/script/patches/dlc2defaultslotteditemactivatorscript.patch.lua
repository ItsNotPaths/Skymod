-- pex: busy.onactivate 7b1067c4
-- pex: off.onactivate eff647a8
-- pex: on.onactivate ffb4be02
-- Switching played the on or off animation and waited for doneEvent, opened or closed the linked
-- chain, and waited waitTime before the next state. Now the event does the switch and a timer
-- ends the wait; `switching_on` says which way. Busy's 1 s wait after its message held nothing.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.switching_on = rt.bool(false)
	C.__vars.settle = rt.timer_off()
	C.__vars.TickRate = rt.float(0.1)
	local Off, On, Busy = rt.state(C, "off"), rt.state(C, "on"), rt.state(C, "busy")

	local function rest(self, on)
		self:GotoState(self.DoOnce and "Done" or (on and "on" or "off"))
	end

	local function start(self, on)
		self.switching_on = on
		world.Form.RegisterForAnimationEvent(self, self, self.doneEvent)
		world.ObjectReference.PlayAnimation(self, on and self.onAnim or self.offAnim)
	end

	function Off:OnActivate(akActivator)
		self:GotoState("busy")
		if world.ObjectReference.GetItemCount(akActivator, self.requiredItem) >= 1 or self.noItemRequired then
			if not self.doesNotRemoveItem then world.ObjectReference.RemoveItem(akActivator, self.requiredItem, 1, self.silenceContainerMessage) end
			return start(self, true)
		end
		if akActivator == world.Game.GetPlayer() and self.itemNeededMessage then world.Message.Show(self.itemNeededMessage) end
		rest(self, true)
	end

	function On:OnActivate(akActivator)
		self:GotoState("busy")
		if self.itemIsNotRemovable then return self:GotoState("on") end
		if not self.doesNotRemoveItem then world.ObjectReference.AddItem(akActivator, self.requiredItem, 1, self.silenceContainerMessage) end
		start(self, false)
	end

	function Busy:OnActivate(akActivator)
		if self.busyMessage then world.Message.Show(self.busyMessage) end
	end

	local function opens(r)
		return r and (rt.cast(r, "default2stateActivator") or rt.cast(world.ObjectReference.GetBaseObject(r), "Door"))
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= self.doneEvent or self.settle ~= nil then return end
		local on = self.switching_on
		world.ObjectReference.Activate(self, self, true)
		self.isOn = on
		if on and self.itemIsNotRemovable then world.ObjectReference.SetDestroyed(self, true) end
		local link = world.ObjectReference.GetLinkedRef(self)
		while opens(link) do
			rt.call(link, "SetOpen", on)
			link = world.ObjectReference.GetLinkedRef(link)
		end
		self.settle = self.waitTime
	end

	function Busy:OnTick()
		if self.settle == nil or self.settle > 0 then return end
		self.settle = nil
		rest(self, self.switching_on)
	end
end
