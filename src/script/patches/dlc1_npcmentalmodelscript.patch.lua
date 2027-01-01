-- pex: dismiss 2cd1fe0a f40e4040
-- pex: finishwaiting 464a5349 b5786f89
-- FinishWaiting re-evaluated Serana's package once Dismiss (2 s DismissFollower) returned. It now
-- waits for DialogueFollower to leave "Dismissing" (`packageOwed`). Dismiss is unchanged: its
-- SetPlayerTeammate(false) repeats what DismissFollower already did at once.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.TickRate = rt.float(0.1)
	C.__vars.packageOwed = rt.bool(false) -- Serana's package is not re-evaluated since the dismissal
	local split_tick = C.__fn.ontick

	function C:FinishWaiting()
		self.IsWaiting = false
		local actor = world.ReferenceAlias.GetReference(self.RNPC)
		if actor then world.Actor.SetActorValue(actor, "WaitingForPlayer", 0) end
		if self.CanBeDismissed then
			self:DisengageFollowBehavior()
			self:Dismiss()
			self.packageOwed = true
			self:OnTick()
		else
			rt.call(self.RNPC, "TryToEvaluatePackage") -- no dismissal started, so no wait either
		end
	end

	function C:OnTick()
		split_tick(self)
		if not self.packageOwed then return end
		if rt.call(rt.cast(self.DialogueFollower, "DialogueFollowerScript"), "GetState") == "Dismissing" then return end
		self.packageOwed = false
		rt.call(self.RNPC, "TryToEvaluatePackage")
	end
end
