-- pex: setup 9abc6779
-- Setup itself has no wait; it is here only because it calls FragmentTracking.AllFragmentsStolen,
-- which sits in the latent closure elsewhere. Nothing after that call in Setup depends on its
-- result, so Setup is a faithful copy: the call is now start-and-return, everything else unchanged.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	function C:Setup()
		rt.call(self.FragmentTracking, "AllFragmentsStolen")

		world.ReferenceAlias.ForceRefTo(self.MeleeTreeCompanion, self.Aela)
		if not world.Actor.IsDead(self.Torvar) then
			world.ReferenceAlias.ForceRefTo(self.RangedGateCompanion, self.Torvar)
		elseif not world.Actor.IsDead(self.Athis) then
			world.ReferenceAlias.ForceRefTo(self.RangedGateCompanion, self.Athis)
		end

		rt.call(self.RangedGateCompanion, "TryToMoveTo", self.GateSpot)
		rt.call(self.MeleeTreeCompanion, "TryToMoveTo", self.TreeSpot)

		if world.ReferenceAlias.GetReference(self.Gawker1) then world.ObjectReference.MoveTo(world.ReferenceAlias.GetReference(self.Gawker1), self.Gawker1Spot) end
		if world.ReferenceAlias.GetReference(self.Gawker2) then world.ObjectReference.MoveTo(world.ReferenceAlias.GetReference(self.Gawker2), self.Gawker2Spot) end
		if world.ReferenceAlias.GetReference(self.Gawker3) then world.ObjectReference.MoveTo(world.ReferenceAlias.GetReference(self.Gawker3), self.Gawker3Spot) end
		if world.ReferenceAlias.GetReference(self.Gawker4) then world.ObjectReference.MoveTo(world.ReferenceAlias.GetReference(self.Gawker4), self.Gawker4Spot) end

		world.ObjectReference.Disable(self.KodlakHammer)

		local actor = world.ReferenceAlias.GetReference(self.Vilkas)
		if actor then
			world.ObjectReference.AddItem(actor, self.VilkasHelmet, 1)
			world.Actor.EquipItem(actor, self.VilkasHelmet)
		end
	end
end
