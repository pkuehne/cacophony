Feature: Coming back after a refresh or lost connection
  Phones sleep and Wi-Fi drops. People keep their place.

  Background:
    Given an open room

  @FR-02.7 @AC-07
  Scenario: Resuming keeps the same identity
    Given "Ann" has joined
    When "Ann" loses connection
    Then the host sees "Ann" as disconnected
    When "Ann" reconnects
    Then "Ann" has the same identity as before
    And there is 1 person in the room

  @FR-02.7 @FR-05.6 @AC-07
  Scenario: Resuming returns to the running activity with its current state
    Given "Ann" has joined
    And "Quiz" is running
    And the module shares the state "question 1"
    And the module gives "Ann" the private state "your answer"
    When "Ann" loses connection
    And the module shares the state "question 2"
    And "Ann" reconnects
    Then "Ann" is in the activity
    And "Ann" starts with shared state "question 2" and private state "your answer"

  @FR-05.3
  Scenario: The module is told who dropped out and came back
    Given "Ann" has joined
    And "Quiz" is running
    When "Ann" loses connection
    Then the module hears that "Ann" did "disconnect"
    When "Ann" reconnects
    Then the module hears that "Ann" did "reconnect"

  Scenario: A second tab takes over from the first
    Given "Ann" has joined
    When "Ann" opens the room in a second tab
    Then the first tab is told "replaced"
    And there is 1 person in the room
    And the host sees "Ann" as connected

  @FR-05.7 @AC-07
  Scenario: An action retried after a reconnect happens once
    Given "Ann" has joined
    And "Quiz" is running
    When "Ann" sends the action "answer" as request "r1"
    And "Ann" loses connection
    And "Ann" reconnects
    And "Ann" sends the action "answer" as request "r1"
    Then "Ann" gets a positive answer to "r1"
    And the module received 1 action

  Scenario: A join whose answer was lost can be repeated safely
    When "Ann" asks to join but never hears back
    And "Ann" repeats the same request
    Then "Ann" is in the lobby
    And "Ann" has a credential
    And there is 1 person in the room

  @FR-05.6
  Scenario: A silent connection is noticed
    Given connections count as lost after 1 second of silence
    And "Ann" has joined
    When "Ann" goes silent
    Then the host sees "Ann" as disconnected
