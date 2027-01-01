-- pex: processhitevent 64bbd0ad 5cb2304f
-- pex: waitandshake 33a72087
-- ProcessHitEvent played the hit side's animation, called waitAndShake (a fixed 2 s shake), then
-- enabled the next trigger and advanced that side's state; the final trigger shook twice more
-- (1.2 s apart) before finishing. `pendingHit` names which side is mid-shake, a fact ProcessHitEvent
-- itself sets before the wait. waitAndShake stays a real callable with its own guard, unrelated to
-- the dispatch (ProcessHitEvent does its own shake so a caller of either sees the right wait).
local rt = require('skymod.rt')
local world = require('skymod.world')

local Hit = rt.sequence("Idle", "Shaking", "Finalizing1", "Finalizing2")
local Shake = rt.sequence("Idle", "Waiting")

return function(C)
	C.__vars.hit = Hit.Idle
	C.__vars.hitT = rt.timer(0.0)
	C.__vars.pendingHit = rt.form("ObjectReference")
	C.__vars.shake = Shake.Idle
	C.__vars.shakeT = rt.timer(0.0)
	C.__vars.TickRate = rt.float(0.05)

	function C:waitAndShake()
		if self.shake ~= Shake.Idle then return end -- a run happens once
		world.Game.ShakeCamera(nil, 0.5, 0)
		world.Game.ShakeController(0.4, 0.4, 2.0)
		self.shake, self.shakeT = Shake.Waiting, 2.0
	end

	local Waiting = rt.state(C, "waiting")
	function Waiting:ProcessHitEvent(hitRef)
		if self.hit ~= Hit.Idle then return end -- a run happens once
		local right, left = self.dlc2bloodskaldoorrightref, self.dlc2bloodskaldoorleftref
		if hitRef == self.dlc2bloodskaldoorhittriggerr001 then
			world.ObjectReference.PlayAnimation(right, "Play01")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerr002 then
			world.ObjectReference.PlayAnimation(right, "Play02")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerr003 then
			world.ObjectReference.PlayAnimation(right, "Play03")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerl001 then
			world.ObjectReference.PlayAnimation(left, "Play01")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerl002 then
			world.ObjectReference.PlayAnimation(left, "Play02")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerl003 then
			world.ObjectReference.PlayAnimation(left, "Play03")
		elseif hitRef == self.dlc2bloodskaldoorhittriggerfinal then
			self:GotoState("done")
			world.Sound.Play(self.qstgreybeardrumble, right)
			world.Game.ShakeCamera(nil, 1.0, 0.0)
			world.Game.ShakeController(self.controllershakel, self.controllershaker, self.controllershakeduration)
			self.pendingHit, self.hit, self.hitT = hitRef, Hit.Finalizing1, 1.2
			return
		else
			return
		end
		world.Game.ShakeCamera(nil, 0.5, 0)
		world.Game.ShakeController(0.4, 0.4, 2.0)
		self.pendingHit, self.hit, self.hitT = hitRef, Hit.Shaking, 2.0
	end

	function C:OnTick()
		if self.shake == Shake.Waiting and self.shakeT <= 0 then self.shake = Shake.Idle end
		if self.hitT > 0 then return end
		if self.hit == Hit.Shaking then
			local hitRef = self.pendingHit
			if hitRef == self.dlc2bloodskaldoorhittriggerr001 then
				world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerr002)
				self.rightsidestate = 1
			elseif hitRef == self.dlc2bloodskaldoorhittriggerr002 then
				world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerr003)
				self.rightsidestate = 2
			elseif hitRef == self.dlc2bloodskaldoorhittriggerr003 then
				self.rightsidestate = 3
				if self.rightsidestate == 3 and self.leftsidestate == 3 then
					world.ObjectReference.PlayAnimation(self.dlc2bloodskaldoorrightref, "Play04")
					world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerfinal)
				end
			elseif hitRef == self.dlc2bloodskaldoorhittriggerl001 then
				world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerl002)
				self.leftsidestate = 1
			elseif hitRef == self.dlc2bloodskaldoorhittriggerl002 then
				world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerl003)
				self.leftsidestate = 2
			elseif hitRef == self.dlc2bloodskaldoorhittriggerl003 then
				self.leftsidestate = 3
				if self.rightsidestate == 3 and self.leftsidestate == 3 then
					world.ObjectReference.PlayAnimation(self.dlc2bloodskaldoorrightref, "Play04")
					world.ObjectReference.Enable(self.dlc2bloodskaldoorhittriggerfinal)
				end
			end
			self.hit, self.pendingHit = Hit.Idle, nil
		elseif self.hit == Hit.Finalizing1 then
			world.Game.ShakeCamera(nil, 1.0, 0.0)
			world.ObjectReference.PlayAnimation(self.dlc2bloodskaldoorrightref, "Play05")
			self.hit, self.hitT = Hit.Finalizing2, 1.2
		elseif self.hit == Hit.Finalizing2 then
			world.Game.ShakeCamera(nil, 1.0, 0.0)
			self.hit = Hit.Idle
		end
	end
end
