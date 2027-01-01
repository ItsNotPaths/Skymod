-- pex: fragment_87 048ac3cd
-- Fragment_87 played the altar's Down anim, then looped unequip+wait(1) until the rusty mace was
-- off, swapped in the mace of Molag Bal, waited 1 more, then had Molag Bal speak. Now two stages
-- of one timer on OnTick; the class already ticks (S6 split), so this calls that first.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	local orig_tick = C.__fn.ontick
	C.Frag87 = rt.sequence("Idle", "Unequip", "Waiting", "Done")
	C.__vars.frag87stage = C.Frag87.Idle
	C.__vars.frag87t = rt.timer(0.0)
	local S = C.Frag87

	function C:Fragment_87()
		if self.frag87stage ~= S.Idle then return end -- a second start is dropped
		world.Quest.SetObjectiveCompleted(self, 60, true)
		world.Quest.SetObjectiveDisplayed(self, 70, true, false)
		local ref = world.ReferenceAlias.GetReference(self.alias_altar)
		if ref then world.ObjectReference.PlayAnimation(ref, "Down") end
		self.frag87stage = S.Unequip
		self.frag87t = 0.0
		self:OnTick() -- Papyrus checked at once
	end

	function C:OnTick()
		orig_tick(self)
		if self.frag87stage == S.Unequip then
			if self.frag87t > 0 then return end
			local player = world.Game.GetPlayer()
			if world.Actor.GetEquippedWeapon(player, false) == self.da10rustymace then
				world.Actor.UnequipItem(player, self.da10rustymace, true, true)
				self.frag87t = 1.0
				return
			end
			world.ObjectReference.RemoveItem(player, self.da10rustymace, 1, false, nil)
			world.ObjectReference.AddItem(player, self.da10maceofmolagbal, 1, false)
			world.Actor.EquipItem(player, self.da10maceofmolagbal, false, false)
			rt.call(self.achievementsquest, "IncDaedricArtifacts")
			self.frag87stage = S.Waiting
			self.frag87t = 1.0
			return
		end
		if self.frag87stage == S.Waiting then
			if self.frag87t > 0 then return end
			local player = world.Game.GetPlayer()
			local ref = world.ReferenceAlias.GetReference(self.alias_molagbalfinaltalking)
			if ref then world.ObjectReference.Activate(ref, player, false) end
			self.frag87stage = S.Done
		end
	end
end
