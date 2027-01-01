-- pex: onactivate 46f7f6f3
-- Skinning Sinding's corpse read the pick from Show at once. The event now asks; OnTick reads the
-- answer and hands the skin over.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.asking = rt.bool(false)

	local function player() return world.Game.GetPlayer() end

	function C:OnActivate(akActionRef)
		local sinding = world.ReferenceAlias.GetReference(self)
		if not (sinding and world.Actor.IsDead(sinding)) then return end
		local ready = world.Quest.GetCurrentStageID(self.DA05) == 60
			or (world.Quest.IsStageDone(self.DA05, 61) and not world.Quest.IsStageDone(self.DA05, 65))
		if not ready then return end
		self.asking = true
		world.Message.Show(self.SkinMessage)
	end

	function C:OnTick()
		if not self.asking then return end
		local choice = world.Message.Answer(self.SkinMessage)
		if choice < 0 then return world.Message.Show(self.SkinMessage) end
		self.asking = false
		if choice ~= 0 then return end
		world.ObjectReference.AddItem(player(), world.ReferenceAlias.GetReference(self.SindingSkin), 1, false)
		world.Quest.SetCurrentStageID(world.Alias.GetOwningQuest(self), 65)
		local ref = world.ReferenceAlias.GetReference(self)
		if ref then
			world.ObjectReference.BlockActivation(ref, false)
			world.ObjectReference.SetMotionType(ref, 3, true)
		end
		ref = world.ReferenceAlias.GetReference(self.SindingGhost)
		if ref then
			world.ObjectReference.MoveTo(ref, world.ReferenceAlias.GetReference(self), 0.0, 0.0, 0.0, true)
			world.ObjectReference.Enable(ref, true)
		end
		local actor = world.ReferenceAlias.GetReference(self.SindingGhost)
		if actor then world.ObjectReference.SetNoFavorAllowed(actor, true) end
	end
end
