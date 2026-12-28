Feature: A full room
  Thirty people at once is the design target.

  @NFR-03 @NFR-04 @AC-12
  Scenario: Thirty people act, drop out, return and switch activity
    Given an open room
    And 30 people have joined
    And "Relay" is running
    When everyone sends 10 actions
    Then every action was received exactly once
    And 95% of answers arrived within 250 milliseconds
    When everyone loses connection and returns
    Then there are 30 people in the room
    When "Relay" is running
    Then everyone is in the activity

  @NFR-10
  Scenario: Repeated switching leaves nothing behind
    Given an open room
    And "Ann" has joined
    When "Quiz" is launched and ended 30 times
    Then only the room's own listeners remain
    And "Ann" is in the lobby
