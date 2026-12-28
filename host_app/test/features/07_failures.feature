Feature: Staying in control when a module fails
  A broken module must never take the room down with it.

  Background:
    Given an open room
    And "Ann" has joined
    And "Quiz" is running

  @FR-05.8 @AC-11
  Scenario: A crashed module pauses the activity
    When the module crashes
    Then the host is shown the failure "The activity stopped responding."
    And "Ann" sees the activity "paused"

  @FR-05.8
  Scenario: A brief drop with the module's memory intact recovers by itself
    When the module crashes
    And the same module page reconnects
    Then "Ann" sees the activity "running"
    And no failure is shown

  @FR-05.8
  Scenario: A reloaded module has lost its state and is not trusted to continue
    When the module page is reloaded
    Then the host is shown the failure "The activity reloaded and lost its progress."
    And the activity is "paused"

  @FR-05.8
  Scenario: Restarting is a clean launch
    Given the module shares the state "old"
    When the module crashes
    And the host restarts the activity
    Then the activity is "preparing"
    And "Ann" is in the lobby
    And this launch has a new identity

  @FR-03.7
  Scenario: The host can always end a broken activity
    When the module crashes
    And the host ends the activity
    Then "Ann" is in the lobby
    And the room is in the lobby

  Scenario: Actions the module never answered are reported as failed
    Given the module stops answering
    When "Ann" sends the action "answer" as request "r1"
    And the module has received it
    And the module crashes
    Then "Ann" gets the answer "unavailable" to "r1"

  Scenario: A frozen module is noticed
    When the module freezes for longer than allowed
    Then the host is shown the failure "The activity stopped responding."
