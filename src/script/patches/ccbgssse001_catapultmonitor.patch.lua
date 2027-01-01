-- pex: registercatapulthit 3072d077
-- RegisterCatapultHit waited TIME_TO_HIT, the volley's flight. The catapult now keeps that timer
-- and calls this when it runs out (ccbgssse001_catapultctrlscript.patch.lua).
local world = require('skymod.world')

return function(C)
	function C:RegisterCatapultHit()
		if self:ModObjectiveGlobal(1.0, self.CatapultHitCount, self.catapultObjective, world.GlobalVariable.GetValue(self.CatapultHitTotal), true, true, true) then
			world.Quest.SetCurrentStageID(self, self.stageToSetOnDone)
		end
	end
end
