Feature: Coping with network changes
  Hosting depends on a local network, which can disappear or change.

  @FR-01.6 @AC-11
  Scenario: Opening a room without a network
    Given there is no usable network
    And an open room
    Then there is no invitation
    And the host is told how to fix the network
    When the network appears at "127.0.0.1"
    Then there is an invitation for "127.0.0.1"
    And the network problem is gone

  @FR-01.6 @AC-11
  Scenario: Losing the network keeps the room
    Given an open room
    And "Ann" has joined
    When the network disappears
    Then there is no invitation
    And the host sees "Ann" as disconnected
    When the network appears at "127.0.0.1"
    Then "Ann" can reconnect

  @FR-01.6
  Scenario: A changed address means a new code
    Given an open room
    And "Ann" has joined
    When the network appears at "127.0.0.2"
    Then there is an invitation for "127.0.0.2"
    And the host is warned that people may need to scan again

  @FR-01.5
  Scenario: Only the chosen network is served
    Given an open room
    Then the room does not answer on "127.0.0.3"

  @FR-01.7
  Scenario: Returning to the app repairs closed listeners
    Given an open room
    And "Ann" has joined
    When the phone silently closed the app's listeners
    And the host returns to the app
    Then "Ann" can reconnect
