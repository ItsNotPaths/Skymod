-- pex: onactivate 2b6c49f2
-- OnActivate opened the slot (2s anim), let Esbern in, then waited (2s, then poll 1s) for the
-- dialogue with him to end before closing the slot. A stage plus one timer now walks the same
-- steps in OnTick.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Door = rt.sequence("Idle", "Opening", "Settling", "Dialogue", "Closing")
	C.__vars.door = C.Door.Idle
	C.__vars.doorT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.5)
	local S = C.Door

	function C:OnActivate(triggerRef)
		if self.door ~= S.Idle then return end -- a second start is dropped
		if triggerRef ~= world.Game.GetPlayer() then return end
		if world.Quest.IsStageDone(self.MQ202, 150) then return end -- Papyrus compared to 0: not done yet

		self.door = S.Opening
		self.doorT = 2.0
		world.Actor.StopCombat(rt.cast(self.Esbern, "Actor"))
		world.Game.DisablePlayerControls(false, false, false, false, true, false, false, false)
		world.ObjectReference.PlayGamebryoAnimation(self, "openSlot", true)
		world.ObjectReference.Activate(self.Esbern, world.Game.GetPlayer())
		world.Game.EnablePlayerControls(false, false, false, false, true, false, false, false)
	end

	function C:OnTick()
		if self.door == S.Idle or self.doorT > 0 then return end
		if self.door == S.Opening then
			self.door = S.Dialogue -- the 2s settle and the 1s dialogue poll are the same test
		end
		if self.door == S.Dialogue then
			if world.ObjectReference.IsInDialogueWithPlayer(rt.cast(self.Esbern, "Actor")) then
				self.doorT = 1.0
				return
			end
			self.door = S.Closing
		end
		if self.door == S.Closing then
			self.door = S.Idle
			world.ObjectReference.PlayGamebryoAnimation(self, "closeSlot", true)
		end
	end
end
