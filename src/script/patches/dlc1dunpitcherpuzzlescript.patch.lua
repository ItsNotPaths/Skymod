-- pex: waiting.onactivate 3da07c05
-- Placing or taking the pitcher played its animation and waited for "done", shook the room, then
-- played the linked door's Open or Close and waited for it. Now the pitcher's event starts the
-- door and OnTick in busy waits for the door's animation; `inserting` says which way.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Step = rt.sequence("Idle", "Pitcher", "Door")
	local S = C.Step
	C.__vars.step = S.Idle
	C.__vars.inserting = rt.bool(false)
	C.__vars.TickRate = rt.float(0.1)
	local Waiting, Busy = rt.state(C, "waiting"), rt.state(C, "busy")

	local function start(self, inserting, anim)
		self.inserting = inserting
		self.step = S.Pitcher
		world.Form.RegisterForAnimationEvent(self, self, "done")
		world.ObjectReference.PlayAnimation(self, anim)
	end

	function Waiting:OnActivate(akActionRef)
		local player = world.Game.GetPlayer()
		if akActionRef ~= player then return end
		self:GotoState("busy")
		self.myLink = world.ObjectReference.GetLinkedRef(self)
		if self.bInserted then
			world.ObjectReference.AddItem(player, self.pitcher)
			return start(self, false, "Take")
		end
		if world.ObjectReference.GetItemCount(player, self.pitcher) < 1 then
			world.Message.Show(self.myMessage)
			return self:GotoState("waiting")
		end
		world.ObjectReference.RemoveItem(player, self.pitcher)
		start(self, true, "Place")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if self.step ~= S.Pitcher or akSource ~= self or asEventName ~= "done" then return end
		self.bInserted = self.inserting
		if self.myDust then world.ObjectReference.Activate(self.myDust, self) end
		world.Game.ShakeCamera(self, 0.3, 2)
		world.Game.ShakeController(0.7, 0.7, 2)
		if self.myLink then world.ObjectReference.PlayAnimation(self.myLink, self.inserting and "Open" or "Close") end
		self.step = S.Door
	end

	function Busy:OnTick()
		if self.step ~= S.Door then return end
		if self.myLink and world.ObjectReference.IsAnimRunning(self.myLink, self.inserting and "Open" or "Close") then return end
		self.step = S.Idle
		self:GotoState("waiting")
	end
end
