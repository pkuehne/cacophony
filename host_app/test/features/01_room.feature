Feature: Hosting a room
  One person hosts from their phone. Everything lives on that phone and
  disappears when the room ends.

  @FR-01.1 @FR-01.4
  Scenario: Opening a room produces an invitation
    Given an open room
    Then the room is in the lobby
    And the invitation contains the room's address, port and a secret

  @FR-01.2
  Scenario: Every room has its own identity and secret
    Given an open room
    When the host ends the room and opens another
    Then the new room has a different identity and secret

  @FR-01.3
  Scenario: The host's phone serves the join page itself
    Given an open room
    When someone opens the join address
    Then the join page is returned
    And the page may only load content from the host

  @FR-01.8 @AC-14
  Scenario: Ending the room ends it for everyone
    Given an open room
    And "Ann" has joined
    And "Quiz" is running
    When the host ends the room
    Then "Ann" is told "ended"
    And neither address accepts connections any more

  @FR-01.8 @AC-14
  Scenario: Nothing carries over into the next room
    Given an open room
    And "Ann" has joined
    When the host ends the room and opens another
    Then nobody is in the room
    And "Ann" cannot come back with the old credential
    And the old invitation is refused
