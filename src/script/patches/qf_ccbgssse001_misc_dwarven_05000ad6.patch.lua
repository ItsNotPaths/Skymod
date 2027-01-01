-- pex: fragment_0 1c73a0ca
-- Fragment_0 called Rise() then waited 3 s before finishing the scene. Rise no longer blocks, so
-- OnTick here waits for the column's riseStage to reach Done, then holds 3 s, then finishes.
local rt = require('skymod.rt')

return function(C)
	C.Frag0Stage = rt.sequence("Idle", "Rising", "Holding", "Done")
	C.__vars.frag0Stage = C.Frag0Stage.Idle
	C.__vars.frag0T = rt.timer(0.0)
	C.__vars.frag0Steam = rt.form("ObjectReference")
	local S = C.Frag0Stage

	function C:Fragment_0()
		if self.frag0Stage ~= S.Idle then return end -- a second start is dropped
		local steam = self.alias_steam:GetRef()
		if steam then steam:Enable(true) end
		self.revealmusic:Add()
		local ref = self.alias_stairs:GetRef()
		if ref then ref:PlayAnimation("Raise") end
		ref = rt.cast(self.alias_columnchest:GetRef(), "ccbgssse001_dwarvencolumnscript")
		if ref then ref:Rise() end
		self.frag0Steam = steam
		self.frag0Stage = S.Rising
	end

	function C:OnTick()
		if self.frag0Stage == S.Idle or self.frag0Stage == S.Done then return end
		if self.frag0Stage == S.Rising then
			local column = rt.cast(self.alias_columnchest:GetRef(), "ccbgssse001_dwarvencolumnscript")
			if column and column.riseStage < column.riseStage.seq.Done then return end
			self.frag0Stage = S.Holding
			self.frag0T = 3.0
			return
		end
		if self.frag0Stage == S.Holding then
			if self.frag0T > 0 then return end
			self:CompleteAllObjectives()
			self.miscquests:SetQuestComplete(rt.cast(self, "Quest"), false)
			if self.frag0Steam then self.frag0Steam:Disable(true) end
			local player = rt.static("Game", "GetPlayer")
			local ref = self.alias_spider1ambush1:GetRef()
			if ref then ref:Activate(player, false) end
			ref = self.alias_spider1ambush2:GetRef()
			if ref then ref:Activate(player, false) end
			ref = rt.cast(self.alias_dynamoholder1:GetRef(), "ccbgssse001_dynamotriggerscript")
			if ref then ref:AllowItemRemoval() end
			ref = rt.cast(self.alias_dynamoholder2:GetRef(), "ccbgssse001_dynamotriggerscript")
			if ref then ref:AllowItemRemoval() end
			self.frag0Stage = S.Done
		end
	end
end
