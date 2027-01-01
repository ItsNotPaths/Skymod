-- pex: startcwgovernmentquestifcapital c2200aef
-- StartCWGovernmentQuestIfCapital sent CWGovernmentStart and then polled every 1 s until
-- CWGovernmentScript cleared WaitingForCallBackFromCWGovernment. It now sends and returns; the flag
-- is the published fact, and the stage 0 fragment waits on it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	function C:StartCWGovernmentQuestIfCapital()
		if self.WaitingForCallBackFromCWGovernment then return end
		local garrisonLoc, cws = world.LocationAlias.GetLocation(self.Garrison), self.CWs
		if not (garrisonLoc and cws and world.Form.HasKeyword(garrisonLoc, rt.get(cws, "CWCapital"))) then return end
		self.WaitingForCallBackFromCWGovernment = true
		world.Keyword.SendStoryEvent(rt.get(cws, "CWGovernmentStart"), garrisonLoc)
	end
end
