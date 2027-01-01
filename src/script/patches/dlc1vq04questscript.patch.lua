-- pex: seranabite 1817529c
-- SeranaBite waited for DLC1VampireTurnScript.ReceiveSeranasGift (the gift's turn) before it moved
-- the quest on. It now waits in "Biting" until the turn script's `gift` run is Idle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	local Biting = rt.state(C, "Biting")

	function C:SeranaBite()
		self:GotoState("Biting")
		rt.call(self.pDLC1VampireTurn, "ReceiveSeranasGift", world.ReferenceAlias.GetReference(self.pDLC1VQ04RNPCAlias))
		self:OnTick()
	end

	function Biting:SeranaBite() end -- a run is under way

	function Biting:OnTick()
		if self.pDLC1VampireTurn.gift.name ~= "Idle" then return end
		self:GotoState("")
		world.GlobalVariable.SetValue(self.pDLC1VQ04BecameVamp, 1)
		world.GlobalVariable.SetValue(self.pDLC1VQ04SafeToEnter, 1)
		world.ObjectReference.Disable(self.pDLC1VQ04VampireToggle)
		world.ObjectReference.Disable(self.pDLC1VQ04PortalAreaEffectTriggerRef)
		rt.set(self.MM, "IsWillingToWait", false)
		rt.call(self.MM, "EngageFollowBehavior", false)
		rt.call(self.pDLC1VQ04RNPCAlias, "TryToEvaluatePackage")
		world.Game.EnablePlayerControls()
		world.Quest.SetObjectiveCompleted(self, 100, true)
		world.Quest.SetObjectiveDisplayed(self, 120, true)
	end
end
