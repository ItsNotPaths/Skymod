-- pex: trytoaddmudcrabally a940b11b
-- TryToAddMudcrabAlly waited while `working` was set. Every body that sets it also clears it
-- with no wait between, so no call ever sees it set: the wait loop is gone.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	function C:TryToAddMudcrabAlly(akTarget, akCaster)
		local aliases = self.crabAliases
		local n = rt.alen(aliases)
		if self.mudcrabAllyCount >= n then return nil end
		world.EffectShader.Play(self.AnimalAllyFXS, akTarget)
		world.Actor.StopCombat(akTarget)
		world.Actor.StopCombat(akCaster)
		self.mudcrabAllyCount = self.mudcrabAllyCount + 1
		world.Actor.SetPlayerTeammate(akTarget, true, false)
		for i = 0, n - 1 do
			local a = rt.aget(aliases, i)
			if a and not world.ReferenceAlias.GetReference(a) then
				world.ReferenceAlias.ForceRefTo(a, akTarget)
				return a
			end
		end
		return nil
	end
end
