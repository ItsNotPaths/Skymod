-- pex: solution.onactivate d96262c5 c16ffeb3
-- pex: start.onactivate ae7021da
-- Start waited 3 s before lighting the first line. The solution played Line06 and "open" on the
-- puzzle base, each waited for. Now a timer and OnTick polls on the base's animations do it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.Step = rt.sequence("Idle", "Starting", "Line06", "Opening")
	local S = C.Step
	C.__vars.step = S.Idle
	C.__vars.t = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.1)
	local Start, Solution, Done = rt.state(C, "Start"), rt.state(C, "Solution"), rt.state(C, "done")

	function Start:OnActivate(triggerRef)
		if world.Actor.IsInCombat(world.Game.GetPlayer()) then return end
		self:GotoState("Solution")
		self.step = S.Starting
		self.t = 3.0
	end

	function Solution:OnTick()
		if self.step ~= S.Starting or self.t > 0 then return end
		self.step = S.Idle
		world.ObjectReference.Activate(self.puzzleBase, self.puzzleBase)
		world.ObjectReference.PlayAnimation(self.puzzleBase, "Line01")
		world.Sound.Play(self.QSTSeranaTombMagicAmbience2D, self.puzzleBase)
	end

	-- each lit line locks the brazier before it; a brazier moved away unlocks it again
	function Solution:OnActivate(triggerRef)
		local base = self.puzzleBase
		local function b(n) return self["Brazier0" .. n .. "Script"] end
		local function s(n) return rt.get(b(n), "solved") end
		if self.LightPoint == 1 and s(1) then
			self.LightPoint = 2
			world.ObjectReference.PlayAnimation(base, "Line02")
		elseif self.LightPoint == 2 and not s(1) then
			self.LightPoint = 1
			world.ObjectReference.PlayAnimation(base, "Line01")
		end
		for n = 2, 4 do -- lines 3..5: braziers 1..n solved lights line n+1
			local lower = true
			for k = 1, n - 1 do lower = lower and s(k) end
			if self.LightPoint == n and lower and s(n) then
				world.ObjectReference.PlayAnimation(base, "Line0" .. (n + 1))
				self.LightPoint = n + 1
				rt.set(b(n - 1), "Locked", true)
			elseif self.LightPoint == n + 1 and lower and not s(n) then
				self.LightPoint = n
				world.ObjectReference.PlayAnimation(base, "Line0" .. n)
				rt.set(b(n - 1), "Locked", false)
			end
		end
		if self.LightPoint ~= 5 then return end
		for n = 1, 5 do if not s(n) then return end end
		self:GotoState("done")
		rt.set(b(4), "Locked", true)
		world.ObjectReference.PlayAnimation(base, "Line06")
		self.step = S.Line06
	end

	function Done:OnTick()
		if self.step == S.Line06 and not world.ObjectReference.IsAnimRunning(self.puzzleBase, "Line06") then
			for n = 1, 5 do rt.call(self["Brazier0" .. n .. "Script"], "GotoState", "done") end
			rt.call(self.puzzleBase, "RampRumble", 1, 4, 1500)
			world.ObjectReference.PlayAnimation(self.puzzleBase, "open")
			self.step = S.Opening
		elseif self.step == S.Opening and not world.ObjectReference.IsAnimRunning(self.puzzleBase, "open") then
			self.step = S.Idle
			world.ObjectReference.Enable(self.coffinActivator)
			rt.call(self.gate, "SetOpen", false)
			world.ObjectReference.Disable(self)
		end
	end
end
