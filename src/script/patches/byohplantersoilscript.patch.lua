-- pex: planted.onactivate 533e9577
-- Clearing a planted planter asked to confirm, then read the pick at once. The event now asks;
-- OnTick in "planted" reads the answer. empty:OnActivate only reads Actor.ShowGiftMenu (no gift
-- screen yet) and is untouched.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)
	local Planted = rt.state(C, "planted")

	local function player() return world.Game.GetPlayer() end

	function Planted:OnActivate(TriggerRef)
		if TriggerRef ~= player() then return end
		self.asking = true
		world.Message.Show(self.PlanterClearMessage)
	end

	function Planted:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.PlanterClearMessage)
		if choice < 0 then return world.Message.Show(self.PlanterClearMessage) end
		self.asking = false
		self.ClearPlanterChoice = choice
		if choice ~= 1 then return end
		local planter = self.PlanterContainer
		if planter then
			if rt.get(planter, "PlantedFloraRef") then world.ObjectReference.Delete(rt.get(planter, "PlantedFloraRef")) end
			rt.set(planter, "PlantedFloraRef", nil)
			rt.set(planter, "PlantedFloraBase", nil)
		end
		world.ObjectReference.PlayAnimation(self, "PlayAnim01")
		self:GotoState("empty")
		if self.PlanterContainer then world.ObjectReference.Activate(self.PlanterContainer, player(), false) end
	end
end
