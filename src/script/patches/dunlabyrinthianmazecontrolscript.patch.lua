-- pex: solvemaze 25297b80
-- solveMaze: open the portal, place the dremora, wait for the player to arrive and for the
-- dremora to be hurt, swap both out with summon FX, call in two atronachs, then wait for the
-- dremora's death. A named stage plus one timer walks the steps in OnTick; a step that sets no
-- wait lets the next one run in the same tick, as Papyrus runs on without a Wait.
local rt = require('skymod.rt')
local world = require('skymod.world')

local S = rt.sequence("Idle", "PortalOn", "AwaitPlayer", "AwaitHurt", "DremoraOut", "PlayerOut",
	"Reinforce", "Atronach1", "Atronach2", "AwaitDeath", "Done")

local steps = {}

steps[S.PortalOn] = function(self)
	world.ObjectReference.PlayAnimation(self.myPortal, "playAnim02")
	self.dremora = world.ObjectReference.PlaceAtMe(self.dremoraPoint, self.lvlDremoraMelee)
	if not self.dremora then return S.Done end
	world.ObjectReference.AddItem(self.dremora, self.dunLabyrinthianMazeCircletReward, 1)
	world.Actor.EquipItem(self.dremora, self.dunLabyrinthianMazeCircletReward, true)
	return S.AwaitPlayer
end

steps[S.AwaitPlayer] = function(self)
	if world.ObjectReference.GetDistance(world.Game.GetPlayer(), self.summonPoint) > 256 then
		self.solveT = 2.0
		return nil
	end
	return S.AwaitHurt
end

steps[S.AwaitHurt] = function(self)
	if world.Actor.GetActorValuePercentage(self.dremora, "Health") > 0.75 then
		self.solveT = 1.0
		return nil
	end
	world.ObjectReference.Disable(self.myPortal)
	world.ObjectReference.PlaceAtMe(self.dremora, self.summonTargetFXActivator)
	self.solveT = 0.33
	return S.DremoraOut
end

steps[S.DremoraOut] = function(self)
	world.ObjectReference.MoveTo(self.dremora, self.reappearDremoraPoint)
	world.ObjectReference.PlaceAtMe(world.Game.GetPlayer(), self.summonTargetFXActivator)
	self.solveT = 0.33
	return S.PlayerOut
end

steps[S.PlayerOut] = function(self)
	world.ObjectReference.MoveTo(world.Game.GetPlayer(), self.reappearPlayerPoint)
	world.ObjectReference.PlaceAtMe(self.reappearPlayerPoint, self.summonTargetFXActivator)
	world.ObjectReference.PlaceAtMe(self.reappearDremoraPoint, self.summonTargetFXActivator)
	self.solveT = 1.75
	return S.Reinforce
end

steps[S.Reinforce] = function(self)
	world.ObjectReference.PlaceAtMe(self.atronach01SummonPoint, self.summonTargetFXActivator)
	self.solveT = 0.33
	return S.Atronach1
end

steps[S.Atronach1] = function(self)
	world.ObjectReference.PlaceAtMe(self.atronach01SummonPoint, self.lvlAtronachAny)
	world.ObjectReference.PlaceAtMe(self.atronach02SummonPoint, self.summonTargetFXActivator)
	self.solveT = 0.33
	return S.Atronach2
end

steps[S.Atronach2] = function(self)
	world.ObjectReference.PlaceAtMe(self.atronach02SummonPoint, self.lvlAtronachAny)
	return S.AwaitDeath
end

steps[S.AwaitDeath] = function(self)
	if not world.Actor.IsDead(self.dremora) then
		self.solveT = 1.0
		return nil
	end
	return S.Done
end

return function(C)
	C.__vars.solve = S.Idle
	C.__vars.solveT = rt.timer(0.0)
	C.__vars.dremora = rt.form("Actor")

	function C:solveMaze()
		if self.solve ~= S.Idle then return end -- checkMaze's hasSolved already guards this
		world.ObjectReference.Enable(self.myPortal)
		self.solve, self.solveT = S.PortalOn, 0.1
	end

	function C:OnTick()
		while steps[self.solve] and self.solveT <= 0 do
			local next = steps[self.solve](self)
			if not next then return end
			self.solve = next
		end
	end
end
