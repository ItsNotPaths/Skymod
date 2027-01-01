-- pex: setopen 5efc0641
-- SetOpen waited out any run already busy, then waited 2 s between the open animation and
-- activating the linked stair. Both become states: Busy drops a second start, the wait is a timer.
local rt = require('skymod.rt')
local world = require('skymod.world')

return function(C)
    C.__vars.openT = rt.timer(0.0)
    C.__vars.TickRate = rt.float(0.1)

    function C:SetOpen(abOpen)
        if self:GetState() == "busy" then return end -- a second start is dropped
        self.isAnimating = true
        self.DweBREntranceStair = world.ObjectReference.GetLinkedRef(self)
        self:GotoState("busy")
        world.Debug.Trace(tostring(self) .. " Unlocking")
        world.ObjectReference.PlayAnimation(self, self.openAnim)
        self.openT = 2.0
    end
    rt.params(C, "SetOpen", { {"abOpen", true} })

    local Busy = rt.state(C, "busy")
    function Busy:OnTick()
        if self.openT > 0 then return end
        if self.DweBREntranceStair then world.ObjectReference.Activate(self.DweBREntranceStair, self.DweBREntranceStair, false) end
        self:GotoState("done")
        self.isAnimating = false
        local abls = rt.cast(self, "alftandblackreachlockscript")
        if abls then
            abls.isOpen = true
        end
    end
end
