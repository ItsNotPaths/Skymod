-- pex: openportal 62177c39
-- OpenPortal busy-waited on its own state, then a 1 s wait before the rest of the opening.
-- The busy loop is now a drop-while-busy guard; the 1 s wait is a timer read in OnTick, which
-- keeps calling the class's already-split OnTick (closeportal.t) first.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.openT = rt.timer_off()
	C.__vars.quickOpen = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)

	local function player() return world.Game.GetPlayer() end

	function C:OpenPortal(triggerRef, abOpen, abQuickOpen)
		if self:GetState() == "busy" then return end -- dropped, not queued: Papyrus's own call also gets stuck busy here
		self:GotoState("busy")
		if abOpen and (not self.isOpen or abQuickOpen) then
			if self.myStaff then world.ObjectReference.Enable(self.myStaff) end
			if triggerRef == player() then world.ObjectReference.RemoveItem(player(), self.MQ303DragonPriestStaff, 1) end
			world.ObjectReference.Enable(self.QSTSovengardePortalOpenRef)
			self.quickOpen = abQuickOpen
			self.openT = 1.0
		elseif not abOpen and self.isOpen then
			if self.myStaff then world.ObjectReference.Disable(self.myStaff) end
			if triggerRef == player() then world.ObjectReference.AddItem(player(), self.MQ303DragonPriestStaff, 1) end
			world.Form.RegisterForAnimationEvent(self, self.seal, "done") -- ClosePortal (converted) finishes the close
		elseif not abOpen and not self.isOpen and abQuickOpen then
			self:GotoState("waiting")
		end
		-- else: none of the three matched, Papyrus itself leaves state "busy" forever here too
	end

	local split_tick = C.__fn.ontick
	function C:OnTick()
		split_tick(self)
		if self.openT == nil or self.openT > 0 then return end
		self.openT = nil
		world.ObjectReference.Enable(self.QSTSovengardePortalOn2DLPMREF)
		world.ObjectReference.Enable(self.QSTSovengardePortalFarLPMREF)
		world.ObjectReference.Enable(self.QSTSovengardePortalOnMonoLPMREF)
		world.ObjectReference.PlayAnimation(self, "PlayAnim02")
		if self.seal then world.ObjectReference.PlayAnimation(self.seal, self.quickOpen and "StartOpen" or "Open") end
		world.ObjectReference.Enable(self.myLight)
		if self.myDoor then world.ObjectReference.Enable(self.myDoor) end
		self.isOpen = true
		self:GotoState("waiting")
	end
end
