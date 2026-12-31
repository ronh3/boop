local helper = dofile(os.getenv("TESTS_DIRECTORY") .. "/support/boop_test_helper.lua")
local root = helper.repoRoot() .. "/src/"
dofile(root .. "scripts/boop/attacks/infernal.lua")
dofile(root .. "scripts/boop/attacks/unnamable.lua")

describe("companion Maul recovery", function()
  local timers, sent, timerStub, killStub, sendStub, saveStub

  before_each(function()
    helper.reset()
    helper.setClass("Infernal")
    helper.setSpec("Dual Cutting")
    helper.setDenizens({ { id = "42", name = "a test denizen" } })
    helper.setTarget("42", "a test denizen", "80%")
    helper.learnSkills({
      { name = "Duality", group = "Weaponmastery" },
      { name = "Maul", group = "Malignity" },
    })
    boop.config.enabled = true
    boop.config.targetingMode = "auto"
    boop.config.traceEnabled = true
    boop.rage.setReady("maul", true)
    timers, sent = {}, {}
    timerStub = stub(_G, "tempTimer", function(delay, callback)
      timers[#timers + 1] = { delay = delay, callback = callback }
      return #timers
    end)
    killStub = stub(_G, "killTimer", function(_) return true end)
    saveStub = stub(boop.db, "saveConfig", function() end)
    sendStub = stub(_G, "send", function(command)
      sent[#sent + 1] = command
      boop.onDataSendRequest("sysDataSendRequest", command)
    end)
  end)

  after_each(function()
    sendStub:revert()
    saveStub:revert()
    timerStub:revert()
    killStub:revert()
  end)

  it("keeps direct Maul eligible when only the weapon command succeeds", function()
    local first = boop.attacks.choose().standard
    assert.are.equal("hyena maul 42/dsl 42", first)
    assert.is_true(boop.executeAction(first))
    assert.are.same({ "hyena maul 42", "dsl 42" }, sent)
    gmcp.Char.Vitals.bal = "0"
    boop.onBalanceUsed("balance", 2.1)
    boop.onPrompt()
    assert.are.equal("executed", boop.runtime.standardSnapshot().status)
    assert.are.equal(first, boop.attacks.choose().standard)
  end)

  it("replans a retry after the hyena succeeded but the weapon was denied", function()
    boop.config.useQueueing = true
    assert.is_true(boop.executeAction(boop.attacks.choose().standard))
    boop.rage.onHyenaMaulUsed()
    boop.onStandardCommandOutcome("You are stunned and cannot do that.")
    boop.onPrompt()
    boop.onStandardCommandOutcome("You are no longer stunned.")
    boop.onPrompt()
    assert.are.equal("dsl 42", boop.runtime.standardSnapshot().action)
    assert.are.equal("setalias BOOP_ATTACK dsl 42", sent[#sent - 1])
  end)

  for _, pet in ipairs({ "Hyena", "Hound" }) do
    it("observes " .. pet .. " use, rejection and readiness while off", function()
      if pet == "Hound" then
        helper.setClass("Unnamable")
        helper.learnSkill("Maul", "Dominion")
      end
      local function observe(suffix)
        dofile(root .. "triggers/boop_lifecycle/" .. pet .. "_Maul_" .. suffix .. ".lua")
        assert.is_false(boop.config.enabled)
        assert.are.equal(0, #sent)
      end
      boop.ui.setEnabled(false, true)
      observe("Used")
      assert.is_false(boop.state.rage.ready.maul)
      observe("Ready")
      assert.is_true(boop.state.rage.ready.maul)
      observe("Not_Ready")
      assert.is_false(boop.state.rage.ready.maul)
      observe("Ready")
      boop.ui.setEnabled(true, true)
      assert.are.equal(pet:lower() .. " maul 42/dsl 42", boop.attacks.choose().standard)
      assert.are.equal(0, #sent)
    end)
  end

  it("does not override missing skill evidence after a fallback", function()
    helper.setSkillKnown("Maul", false, "Malignity")
    boop.rage.onHyenaMaulUsed()
    timers[boop.state.rage.timers.maul].callback()
    assert.is_nil(boop.state.rage.ready.maul)
    assert.are.equal("dsl 42", boop.attacks.choose().standard)
    assert.are.equal(0, #sent)
  end)

  it("bounds missed evidence without consuming Triumph or accepting stale timeouts", function()
    boop.rage.onTriumphFreeRage()
    boop.rage.onHyenaMaulUsed()
    local first = timers[boop.state.rage.timers.maul]
    assert.is_table(first)
    assert.are.equal(boop.config.rageFallbackSeconds, first.delay)
    boop.rage.onHyenaMaulNotReady()
    local second = timers[boop.state.rage.timers.maul]
    first.callback()
    assert.are.equal("dsl 42", boop.attacks.choose().standard)
    second.callback()
    assert.are.equal("hyena maul 42/dsl 42", boop.attacks.choose().standard)
    assert.is_true(boop.rage.hasFreeNext())
    assert.are.equal(0, #sent)
  end)

  it("invalidates old timers on readiness and reconnect", function()
    boop.rage.onHoundMaulUsed()
    local old = timers[boop.state.rage.timers.maul]
    boop.rage.onHoundMaulReady()
    assert.is_nil(boop.state.rage.timers.maul)
    boop.rage.onHoundMaulNotReady()
    local newer = timers[boop.state.rage.timers.maul]
    boop.rage.onConnectionReset("test")
    assert.is_nil(boop.state.rage.ready.maul)
    boop.rage.onHyenaMaulUsed()
    old.callback()
    newer.callback()
    assert.is_false(boop.state.rage.ready.maul)
  end)
end)
