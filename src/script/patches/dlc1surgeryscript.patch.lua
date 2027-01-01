-- pex: beginsurgery dbfba956 30f21b54
-- Surgery polled the surgeon's dialogue every 0.5 s, opened the limited race menu, then waited in
-- menu mode until it closed. The race menu pauses the world, so nothing after the call can run
-- before it closes; only the dialogue poll is left. As in the original, a player who cannot use the face menu keeps controls disabled.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.inSurgery = rt.bool(false)
	C.__vars.dialoguePoll = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.5)

	local function operate(self)
		if not self:CanUseFaceMenu() then return end
		local player = world.Game.GetPlayer()
		world.ObjectReference.RemoveItem(player, self.Gold001, rt.call(self.DLC1SurgeryCost, "GetValueInt"))
		local angle = world.ObjectReference.GetHeadingAngle(self.Surgeon, player)
		if world.ObjectReference.GetDistance(player, self.PlayerMarker) > self.MoveToMarkerDistance or world.Actor.GetSitState(player) > 0 or angle < -90 or angle > 90 then
			world.ObjectReference.MoveTo(player, self.PlayerMarker)
		end
		for _, slot in ipairs({ 30, 31, 42 }) do world.Actor.UnequipItemSlot(player, slot) end -- head, hair, circlet
		world.ObjectReference.Enable(self.MenuLight)
		if not self:CanUseFaceMenu() then return end
		world.Game.AddAchievement(59)
		world.Game.ShowLimitedRaceMenu() -- (hole race-menu :tags (ui player) :sev gap) no race menu screen: the call does nothing
		world.Game.EnablePlayerControls()
		world.ObjectReference.Disable(self.MenuLight)
	end

	function C:BeginSurgery()
		if self.inSurgery then return end
		world.Game.DisablePlayerControls(true, true, false, false, true, true, true, true, 0)
		self.inSurgery = true
		self.dialoguePoll = 0.0
		self:OnTick()
	end

	function C:OnTick()
		if not self.inSurgery or self.dialoguePoll > 0 then return end
		if world.ObjectReference.IsInDialogueWithPlayer(self.Surgeon) then
			self.dialoguePoll = 0.5
			return
		end
		self.inSurgery = false
		operate(self)
	end
end
