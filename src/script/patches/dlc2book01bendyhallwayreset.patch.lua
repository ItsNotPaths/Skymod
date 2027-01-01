-- pex: oncellattach 9cc9253f aab58048
-- On attach the reset waited 0.25 s, then set the two extending halls to their default state one
-- after the other (each waited for its animation), then re-armed the hall triggers. Now `reset`
-- steps that in OnTick: the delay, then each hall while its default animation plays.
local rt = require('skymod.rt')

return function(C)
	C.Reset = rt.sequence("Idle", "Delay", "Hall1", "Hall2")
	local S = C.Reset
	C.__vars.reset = S.Idle
	C.__vars.reset_t = rt.timer(0.0)
	C.__vars.rearm = rt.bool(false) -- the halls were reset to their default: re-arm the triggers after
	C.__vars.TickRate = rt.float(0.1)
	local Resetting = rt.state(C, "Resetting")

	function C:OnCellAttach()
		if self.reset ~= S.Idle then return end
		self.reset = S.Delay
		self.reset_t = 0.25
		self:GotoState("Resetting")
	end

	local function hall(self, n) return rt.cast(self["DLC2Book01AHall00" .. (n + 1)], "DLC2ApoExtendingHallScript") end

	local function start(self)
		self.ExtendingHall001, self.ExtendingHall002 = hall(self, 1), hall(self, 2)
		self.rearm = false
		if self.DLC2Book01ResetHalls:GetValue() == 1 then
			self.BendyHall = self.DLC2Book01AHall001
			if self.DLC2Book01TakenBookInPartA:GetValue() == 1 then
				self.BendyHall:GoToStartingPosition()
				self.DLC2Book01AHall002:Disable()
				self.DLC2Book01AHall002Cap:Disable()
				self.DLC2MQ06HallStaticEnableParent:Enable()
				self.DLC2Book01ResetHalls:SetValue(0)
				return false
			end
			self.BendyHall:GoToStartingPosition()
			if self.ExtendingHall001 then self.ExtendingHall001.IsOpen = true end
			if self.ExtendingHall002 then self.ExtendingHall002.IsOpen = true end
			self.rearm = true
		end
		if self.ExtendingHall001 then self.ExtendingHall001:SetDefaultState() end
		return true
	end

	function Resetting:OnTick()
		if self.reset == S.Delay then
			if self.reset_t > 0 then return end
			if not start(self) then
				self.reset = S.Idle
				return self:GotoState("")
			end
			self.reset = S.Hall1
		end
		if self.reset == S.Hall1 then
			if self.ExtendingHall001 and self.ExtendingHall001.hall ~= "" then return end
			if self.ExtendingHall002 then self.ExtendingHall002:SetDefaultState() end
			self.reset = S.Hall2
		end
		if self.ExtendingHall002 and self.ExtendingHall002.hall ~= "" then return end
		self.reset = S.Idle
		self:GotoState("")
		if not self.rearm then return end
		rt.cast(self.DLC2Book01AHall001Trigger, "DLC2Book01BendyHallwayActivator"):GotoState("Waiting")
		for n = 2, 3 do
			local trigger = self["DLC2Book01AHall00" .. n .. "Trigger"]
			if trigger then trigger:Enable() end
			local ref = rt.cast(trigger, "defaultActivateSelf")
			if ref then ref:GotoState("Waiting") end
		end
		self.DLC2Book01ResetHalls:SetValue(0)
	end
end
