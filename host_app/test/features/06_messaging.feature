Feature: Messages and state between a module and its players
  The platform decides who is speaking and who may listen.

  Background:
    Given an open room
    And "Ann" has joined
    And "Ben" has joined
    And "Quiz" is running

  @FR-05.1 @FR-05.2
  Scenario: The sender comes from the connection, not from the message
    When "Ann" sends an action claiming to be "Ben"
    Then the module sees the action as coming from "Ann"

  @FR-05.2
  Scenario: The module's answer reaches the sender
    When "Ann" sends the action "answer" as request "r1"
    Then "Ann" gets a positive answer to "r1"
    When "Ann" sends the action "illegal" as request "r2"
    Then "Ann" gets the answer "Not allowed" to "r2"

  @FR-05.2
  Scenario: Broadcasts reach everyone
    When the module broadcasts "round over"
    Then "Ann" receives "round over"
    And "Ben" receives "round over"

  @FR-05.2 @AC-08
  Scenario: Private messages reach one person
    When the module sends "you are the spy" to "Ann"
    Then "Ann" receives "you are the spy"
    And "Ben" never sees "you are the spy"

  @FR-05.5 @AC-08
  Scenario: Private state reaches one person
    When the module gives "Ann" the private state "ace of spades"
    Then "Ann" sees the private state "ace of spades"
    And "Ben" never sees "ace of spades"

  @FR-05.5 @AC-08
  Scenario: Reconnecting does not reveal other people's private state
    Given the module gives "Ann" the private state "ace of spades"
    When "Ben" loses connection
    And "Ben" reconnects
    Then "Ben" never sees "ace of spades"

  @FR-05.1
  Scenario: Messages arrive in order
    When the module broadcasts 100 numbered messages
    Then "Ann" receives them all in order

  @FR-05.5
  Scenario: State revisions always increase
    When the module shares the state "one"
    And the module shares the state "two"
    Then "Ann" sees revisions increase and ends with "two"
