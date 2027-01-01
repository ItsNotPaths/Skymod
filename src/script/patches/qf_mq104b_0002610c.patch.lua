-- pex: fragment_47 f4854c91
-- Stage 200 put the watchtower's fort back in the war, then removed the created soldiers and
-- stopped the quest once setOwner's reset was done. That clean-up now waits for CWScript's
-- resettingGarrisons.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.cleanupOwed = rt.bool(false)
	local split_tick = C.__fn.ontick

	local function remove(ref)
		world.ObjectReference.Disable(ref)
		world.ObjectReference.Delete(ref)
	end

	local function cleanup_tick(self)
		if not self.cleanupOwed or rt.cast(self.CW, "CWScript").resettingGarrisons then return end
		self.cleanupOwed = false
		remove(world.ReferenceAlias.GetReference(self.Alias_Messenger))
		remove(world.ReferenceAlias.GetReference(self.Alias_Survivor))
		for i = 1, 6 do remove(world.ReferenceAlias.GetReference(self["Alias_Soldier" .. i])) end
		world.Quest.Stop(self)
	end

	function C:Fragment_47()
		if self.cleanupOwed then return end
		world.Form.UnregisterForUpdate(self)
		world.ObjectReference.Disable(self.FortAttackFXEnableMarker)     -- attack FX (fires) off
		world.ObjectReference.Enable(self.FortAttackNearbySpawnsMarker)  -- nearby encounters back
		world.ObjectReference.Enable(self.FortSoldiersEnableMarker)      -- normal soldiers on
		self.cleanupOwed = true
		rt.call(rt.cast(self.CW, "CWScript"), "AddGarrisonBackToWar", rt.cast(self, "MQ104Script").FortLocation, 0, false)
		cleanup_tick(self)
	end

	function C:OnTick()
		split_tick(self)
		cleanup_tick(self)
	end
end
