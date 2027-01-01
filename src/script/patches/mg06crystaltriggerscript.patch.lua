-- pex: onactivate c9e7e5fa
-- Placing the crystal engaged the armillary from here: Engage on the armillary, waited for
-- TransSeq01, set it to position 1 and opened the three buttons one after another. Now OnTick in
-- Engaging polls the armillary's animation, then each button's state; `raising` is the button.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.raising = rt.int(0)
	C.__vars.TickRate = rt.float(0.1)
	local Engaging = rt.state(C, "Engaging")

	local function button(self, n) return rt.cast(self["Button0" .. n], "MG06ButtonScript") end

	function C:OnActivate(TriggerRef)
		if world.Quest.GetCurrentStageID(self.MG06) ~= 40 or TriggerRef ~= world.Game.GetPlayer() then return end
		local arm = rt.cast(self.ArmillaryRef, "MG06ArmillaryScript")
		if arm.ReadyForSpells ~= 0 or self:GetState() == "Engaging" then return end
		rt.call(arm, "GotoState", "busy")
		world.Quest.SetCurrentStageID(self.MG06, 50)
		world.ObjectReference.RemoveItem(world.Game.GetPlayer(), world.ReferenceAlias.GetReference(self.MG06Crystal), 1)
		world.ObjectReference.PlayAnimation(self.ArmillaryRef, "Engage")
		self.raising = 0
		self:GotoState("Engaging")
	end

	function Engaging:OnTick()
		local n = self.raising
		if n == 0 then
			if world.ObjectReference.IsAnimRunning(self.ArmillaryRef, "Engage") then return end
			local arm = rt.cast(self.ArmillaryRef, "MG06ArmillaryScript")
			arm.ReadyForSpells = 1
			rt.call(arm, "GotoState", "Position01")
			arm.Positionvar = 1
			self.raising = 1
			rt.call(button(self, 1), "Open")
		elseif rt.call(button(self, n), "GetState") ~= "Busy" then
			if n == 3 then
				self.raising = 0
				self:GotoState("")
			else
				self.raising = n + 1
				rt.call(button(self, n + 1), "Open")
			end
		end
	end
end
