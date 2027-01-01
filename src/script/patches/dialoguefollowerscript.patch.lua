-- pex: dismissfollower 95ed6940
-- DismissFollower waited 2 s for the follower's parting line before it cleared the alias. It now
-- returns at once; state "Dismissing" is the published fact until the alias is cleared.
local rt = require('skymod.rt')
local world = require('skymod.world')

local messages = { "FollowerDismissMessage", "FollowerDismissMessageWedding", "FollowerDismissMessageCompanions",
	"FollowerDismissMessageCompanionsMale", "FollowerDismissMessageCompanionsFemale", "FollowerDismissMessageWait" }

return function(C)
	C.__vars.dismissMessage = rt.int(0)
	C.__vars.sayLine = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	rt.params(C, "DismissFollower", { { "iMessage", 0 }, { "iSayLine", 1 } })
	local Dismissing = rt.state(C, "Dismissing")

	local function finish(self)
		world.ReferenceAlias.Clear(self.pFollowerAlias)
		self.iFollowerDismiss = 0
		if self.dismissMessage ~= 2 then world.GlobalVariable.SetValue(self.pPlayerFollowerCount, 0) end -- Companions replace the follower
	end

	function C:DismissFollower(iMessage, iSayLine)
		if self:GetState() == "Dismissing" then return end
		local follower = self.pFollowerAlias and world.ReferenceAlias.GetReference(self.pFollowerAlias)
		if not follower or world.Actor.IsDead(follower) then return end
		world.Message.Show(self[messages[iMessage + 1] or messages[1]])
		world.Actor.StopCombatAlarm(follower)
		rt.call(follower, "AddToFaction", self.pDismissedFollower)
		world.Actor.SetPlayerTeammate(follower, false)
		world.Actor.RemoveFromFaction(follower, self.pCurrentHireling)
		world.Actor.SetActorValue(follower, "WaitingForPlayer", 0)
		world.ObjectReference.RemoveItem(follower, self.FollowerHuntingBow, 999, true)
		world.ObjectReference.RemoveItem(follower, self.FollowerIronArrow, 999, true)
		rt.call(self.HirelingRehireScript, "DismissHireling", world.Actor.GetActorBase(follower))
		self.dismissMessage = iMessage
		if iSayLine ~= 1 then return finish(self) end
		self:GotoState("Dismissing")
		self.sayLine = 2.0
		self.iFollowerDismiss = 1
		world.Actor.EvaluatePackage(follower)
	end

	function Dismissing:OnTick()
		if self.sayLine > 0 then return end
		self:GotoState("")
		finish(self)
	end
end
