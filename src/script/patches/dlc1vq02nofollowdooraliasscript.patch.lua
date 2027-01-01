-- pex: waiting.onactivate 02c12cfa
-- A werewolf player at the blocked door waited for PlayerWerewolfChangeScript.ShiftBack, then the
-- door let them through. The door now stays Busy until the werewolf's `back` run is Idle.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.passer = rt.form("ObjectReference") -- the player the door lets through after the shift back
	C.__vars.TickRate = rt.float(0.1)
	local Waiting, Busy = rt.state(C, "Waiting"), rt.state(C, "Busy")

	local function allowed(self, actorRef)
		if not actorRef then return false end
		for i = 1, 3 do
			local faction = self["AllowDoorFaction0" .. i]
			if faction and world.Actor.IsInFaction(actorRef, faction) then return true end
		end
		return self.myQuest and world.Quest.IsStageDone(self.myQuest, self.myQuestStage)
	end

	function Waiting:OnActivate(akActionRef)
		self:GotoState("Busy")
		local door = world.ReferenceAlias.GetReference(self)
		if not (door and world.ObjectReference.IsActivationBlocked(door)) then return end -- stays Busy, as Papyrus does
		if akActionRef == world.Game.GetPlayer() then
			local q = self.PlayerWerewolfQuest
			if world.Actor.HasMagicEffect(rt.cast(akActionRef, "Actor"), self.WerewolfChangeEffect) or world.Quest.IsRunning(q) then
				world.Game.DisablePlayerControls(false, true, false, false, false, true, false, false)
				self.passer = akActionRef
				local ref = rt.cast(q, "PlayerWerewolfChangeScript")
				if ref then rt.call(ref, "ShiftBack") end
				return self:OnTick()
			elseif self.isMainDoor then
				world.ObjectReference.Activate(door, akActionRef, true)
			end
		elseif allowed(self, rt.cast(akActionRef, "Actor")) then
			world.ObjectReference.Activate(door, akActionRef, true)
		elseif self.DoOnce == 0 then
			world.Message.Show(self.FollowerBlockedMessage)
			self.DoOnce = 1
		end
		self:GotoState("Waiting")
	end

	function Busy:OnTick()
		if not self.passer then return end
		if rt.cast(self.PlayerWerewolfQuest, "PlayerWerewolfChangeScript").back.name ~= "Idle" then return end
		local passer = self.passer
		self.passer = nil
		self:GotoState("Waiting")
		local ref = world.ReferenceAlias.GetReference(self)
		if ref then world.ObjectReference.Activate(ref, passer, true) end
	end
end
