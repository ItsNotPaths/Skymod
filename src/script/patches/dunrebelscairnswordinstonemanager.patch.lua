-- pex: activatebox 2810704e
-- pex: activatesword e0c65af8
-- pex: active.onactivate 61e59741
-- ActivateBox's one Wait(0.5) before the rumble becomes a bool plus a timer. ActivateSword's
-- GetOpenState poll (0.25s) becomes the same shape. Active.OnActivate went Busy, ran one of the
-- two, then straight back to Active; now it stays Busy until whichever one it ran clears its own
-- busy flag, so a second activation stays dropped (the Busy state's OnActivate is already a no-op)
-- until the door work is actually done.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.05)
	C.__vars.boxBusy = rt.bool(false)
	C.__vars.boxT = rt.timer(0.0)
	C.__vars.swordBusy = rt.bool(false)
	C.__vars.doorPollT = rt.timer(0.0)
	local Active = rt.state(C, "active")
	local Busy = rt.state(C, "busy")

	function C:ActivateBox()
		local player = world.Game.GetPlayer()
		local hasSword = world.ObjectReference.GetItemCount(player, self.RebelsCairnBaseSword) > 0
			or world.ObjectReference.GetItemCount(player, self.RebelsCairnUpgradedSword) > 0
		if not hasSword then
			world.Message.Show(self.NoSwordMessage)
			return
		end
		local state = world.ObjectReference.GetOpenState(self.secretDoor)
		if state == 2 or state == 4 then return end
		if world.ObjectReference.GetItemCount(player, self.RebelsCairnBaseSword) > 0 then
			world.ObjectReference.RemoveItem(player, self.RebelsCairnBaseSword, 1, true)
			world.ObjectReference.Disable(self.RebelsCairnInvisibleActivator)
			world.ObjectReference.Enable(self.RebelsCairnBaseSwordActivator)
		else
			world.ObjectReference.RemoveItem(player, self.RebelsCairnUpgradedSword, 1, true)
			world.ObjectReference.Disable(self.RebelsCairnInvisibleActivator)
			world.ObjectReference.Enable(self.RebelsCairnUpgradedSwordActivator)
		end
		world.Quest.SetCurrentStageID(self.dunRebelsCairnQST, 30)
		world.ObjectReference.Activate(self.secretDoor, self)
		self.boxBusy = true
		self.boxT = 0.5
	end

	function C:ActivateSword(triggerRef)
		local state = world.ObjectReference.GetOpenState(self.secretDoor)
		if state == 2 or state == 4 then return end
		local player = world.Game.GetPlayer()
		if triggerRef == self.RebelsCairnBaseSwordActivator then
			world.ObjectReference.AddItem(player, self.RebelsCairnBaseSword, 1, false)
		else
			world.ObjectReference.AddItem(player, self.RebelsCairnUpgradedSword, 1, false)
		end
		world.ObjectReference.Enable(self.RebelsCairnInvisibleActivator)
		world.ObjectReference.Disable(self.RebelsCairnBaseSwordActivator)
		world.ObjectReference.Disable(self.RebelsCairnUpgradedSwordActivator)
		world.ObjectReference.Enable(self.doorCollision)
		world.ObjectReference.Activate(self.secretDoor, self)
		if self.glowOn then
			self.glowOn = false
			world.ObjectReference.DisableNoWait(self.glowVFX, true)
		end
		self.swordBusy = true
		self.doorPollT = 0.0
	end

	function Active:OnActivate(triggerRef)
		self:GotoState("busy")
		if triggerRef == self.RebelsCairnInvisibleActivator then
			self:ActivateBox()
		else
			self:ActivateSword(triggerRef)
		end
	end

	function Busy:OnTick()
		if self.boxBusy and self.boxT <= 0 then
			self.boxBusy = false
			rt.call(self.RebelsCairnInvisibleActivator, "RampRumble", 0.5, 0.25, 1600.0) -- RampRumble's Papyrus defaults; not a native, so not auto-filled
			world.Sound.Play(self.rumbleSFX, self.doorCollision)
		end
		if self.swordBusy and self.doorPollT <= 0 then
			local st = world.ObjectReference.GetOpenState(self.secretDoor)
			if st == 2 or st == 4 then
				self.doorPollT = self.doorPollT + 0.25
			else
				world.ObjectReference.Disable(self.doorCollision)
				self.swordBusy = false
			end
		end
		if not self.boxBusy and not self.swordBusy then
			self:GotoState("active")
		end
	end
end
