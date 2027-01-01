-- pex: waiting.onactivate 9e102b22
-- pex: placetile fa1acb63
-- PlaceTile played the tile's Trigger and waited for "Done", told the moondial, and only then did
-- the activation take the tile from the player. Now the event does both; `placer` is who placed it.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
	C.__vars.placer = rt.form("Actor")
	local Waiting, Busy = rt.state(C, "Waiting"), rt.state(C, "busy")

	function Waiting:OnActivate(ActivateRef)
		local who = rt.cast(ActivateRef, "Actor")
		if not who or world.ObjectReference.GetItemCount(who, self.Tile) <= 0 then return world.Message.Show(self.DLC1VCMoondialNoTileMessage) end
		self.placer = who
		self:PlaceTile()
	end

	function C:PlaceTile()
		world.ObjectReference.SetDestroyed(self, true)
		self:GotoState("busy")
		world.Form.RegisterForAnimationEvent(self, self, "Done")
		world.ObjectReference.PlayAnimation(self, "Trigger")
	end

	function Busy:OnAnimationEvent(akSource, asEventName)
		if akSource ~= self or asEventName ~= "Done" then return end
		self.MoondialScript = rt.cast(self.DLC1VCMoondial, "DLC1VCMoondialScript")
		if self.MoondialScript then rt.call(self.MoondialScript, "SetTilePlaced", self.TileNumber) end
		self:GotoState("done")
		if self.placer then world.ObjectReference.RemoveItem(self.placer, self.Tile, 1) end
		self.placer = nil
	end
end
