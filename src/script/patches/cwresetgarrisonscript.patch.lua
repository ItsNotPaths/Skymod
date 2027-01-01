-- pex: startcwgovernmentquestifcapital c2200aef
-- StartCWGovernmentQuestIfCapital sent CWGovernmentStart and then polled every 1 s until
-- CWGovernmentScript cleared WaitingForCallBackFromCWGovernment. It now sends and returns; the flag
-- is the published fact, and the stage 0 fragment waits on it.
local rt = require('skymod.rt')

return function(C)
	function C:StartCWGovernmentQuestIfCapital()
		if self.WaitingForCallBackFromCWGovernment then return end
		local garrisonLoc, cws = self.Garrison:GetLocation(), self.CWs
		if not (garrisonLoc and cws and garrisonLoc:HasKeyword(cws.CWCapital)) then return end
		self.WaitingForCallBackFromCWGovernment = true
		cws.CWGovernmentStart:SendStoryEvent(garrisonLoc)
	end
end
