-- pex: fragment_4 51f04f1f
-- Extract no longer blocks, so the two lines after it now run before extraction finishes rather
-- than after. Both are idempotent facts (a flag write, an EvaluatePackage also done inside
-- Extract's own OnTick), so the reorder changes nothing observable; body is unchanged.
local world = require('skymod.world')

return function(C)
	function C:Fragment_4()
		local wolf = world.ReferenceAlias.GetReference(self.WolfSpirit)
		if wolf then rt.call(wolf, "Extract", world.ReferenceAlias.GetReference(self.Kodlak)) end
		rt.set(world.Scene.GetOwningQuest(self), "WolfSpiritChill", false)
		rt.call(self.WolfSpirit, "TryToEvaluatePackage")
	end
end
