Feature: Choosing and running activities
  The host launches one activity at a time and everyone follows.

  Background:
    Given an open room

  @FR-04.3
  Scenario: People stay in the lobby while the host sets up
    Given "Ann" has joined
    When the host launches "Quiz"
    Then "Ann" is in the lobby
    And the activity is "preparing"

  @FR-04.3
  Scenario: An activity cannot start until the module is ready
    Given "Ann" has joined
    When the host launches "Quiz"
    And the module loads but still needs "Write a question."
    And the host tries to start
    Then the host is told "Write a question."
    When the module becomes ready
    And the host starts the activity
    Then "Ann" is in the activity

  @FR-04.6
  Scenario: An activity cannot start with too few people
    Given "Ann" has joined
    When the host launches "Relay"
    And the module loads
    And the host tries to start
    Then the host is told "Waiting for 1 more person to join."

  @FR-04.4 @FR-04.7 @AC-05
  Scenario: Switching activities without rejoining
    Given "Ann" has joined
    And "Ben" has joined
    And "Quiz" is running
    When "Relay" is running
    Then "Ann" is in the activity
    And "Ben" is in the activity
    And everyone kept their identity

  @FR-04.7
  Scenario: A fresh launch remembers nothing
    Given "Ann" has joined
    And "Quiz" is running
    And the module shares the state "old"
    And the module gives "Ann" the private state "old secret"
    When "Quiz" is running
    Then "Ann" starts with no state
    And this launch has a new identity

  @FR-04.7 @FR-05.6 @AC-13
  Scenario: Messages for an ended activity are refused
    Given "Ann" has joined
    And "Quiz" is running
    When the host launches "Quiz"
    And "Ann" sends the action "answer" as request "late"
    Then "Ann" gets the answer "stale_activity" to "late"

  @FR-04.7
  Scenario: The module's address stops working when the activity ends
    Given "Ann" has joined
    And "Quiz" is running
    And "Ann" remembers the activity's address
    When the host ends the activity
    Then the remembered address is not found
    And "Ann" is in the lobby

  @FR-04.6 @AC-06
  Scenario: Late arrivals enter an activity that allows it
    Given "Ann" has joined
    And "Quiz" is running
    When "Ben" asks to join
    Then "Ben" is in the activity
    And the module hears that "Ben" did "join"

  @FR-04.6 @AC-06
  Scenario: Late arrivals wait when the activity does not allow it
    Given "Ann" has joined
    And "Ben" has joined
    And "Relay" is running
    When "Cat" asks to join
    Then "Cat" is in the lobby, waiting for "Relay"
    And the module has not heard about "Cat"
    When "Quiz" is running
    Then "Cat" is in the activity

  @FR-04.6
  Scenario: People beyond an activity's own limit wait in the lobby
    Given "Ann" has joined
    And "Ben" has joined
    And "Cat" has joined
    And "Dan" has joined
    When "Quiz" is running
    Then "Dan" is in the lobby, waiting for "Quiz"
    And "Cat" is in the activity

  @FR-04.5
  Scenario: Pausing and resuming
    Given "Ann" has joined
    And "Quiz" is running
    When the host pauses the activity
    Then "Ann" sees the activity "paused"
    And "Ann" sends the action "answer" as request "p1"
    And "Ann" gets the answer "paused" to "p1"
    When the host resumes the activity
    Then "Ann" sees the activity "running"

  @FR-04.2
  Scenario: A disabled activity cannot be launched
    Given the host disables "Quiz"
    When the host tries to launch "Quiz"
    Then the host is told "That activity is not available."
