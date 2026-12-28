Feature: Joining with a name
  Guests need a browser, the invitation and a name. Nothing else.

  Background:
    Given an open room

  @FR-02.4
  Scenario: Automatic admission
    When "Ann" asks to join
    Then "Ann" is in the lobby
    And "Ann" has a credential

  @FR-02.4 @FR-02.5 @AC-03
  Scenario: Approval keeps people waiting without a credential
    Given the host requires approval
    When "Ann" asks to join
    Then "Ann" is waiting for approval
    And "Ann" has received no credential
    When the host lets "Ann" in
    Then "Ann" is in the lobby
    And "Ann" has a credential

  @FR-02.6 @AC-03
  Scenario: The host turns someone away
    Given the host requires approval
    When "Ann" asks to join
    And the host rejects "Ann"
    Then "Ann" is told "rejected"
    And nobody is in the room

  @FR-03.1
  Scenario: Someone gives up while waiting
    Given the host requires approval
    When "Ann" asks to join
    And "Ann" loses connection
    Then nobody is waiting

  @FR-02.2
  Scenario Outline: Unusable names are refused, and the person can correct them
    When someone asks to join as "<name>"
    Then they are asked for a different name because "<reason>"
    When they try again as "Ann"
    Then "Ann" is in the lobby

    Examples:
      | name                       | reason       |
      |                            | invalid_name |
      | abcdefghijklmnopqrstuvwxyz | invalid_name |
      | Host                       | name_taken   |

  @FR-02.3
  Scenario Outline: Names are unique regardless of case, spacing or hidden characters
    Given "Ann Lee" has joined
    When someone asks to join as "<name>"
    Then they are asked for a different name because "name_taken"

    Examples:
      | name          |
      | ann lee       |
      | ANN    LEE    |
      | Ann\u200b Lee |

  @FR-02.2
  Scenario: Names may use any script
    When "Zoë 🎉 林" asks to join
    Then "Zoë 🎉 林" is in the lobby

  @FR-02.3
  Scenario: A disconnected person's name stays reserved
    Given "Ann" has joined
    When "Ann" loses connection
    And someone asks to join as "ann"
    Then they are asked for a different name because "name_taken"

  @FR-02.6 @FR-03.4 @AC-03
  Scenario: A locked room admits nobody new
    Given "Ann" has joined
    And the host locks the room
    When "Ben" asks to join
    Then "Ben" is told "locked"
    And "Ann" can reconnect

  @FR-02.6 @FR-03.4
  Scenario: A full room admits nobody new
    Given the room is limited to 1 person
    And "Ann" has joined
    When "Ben" asks to join
    Then "Ben" is told "full"

  @FR-03.4
  Scenario: Approving someone cannot exceed the limit
    Given the room is limited to 1 person
    And "Ann" has joined
    And the room is limited to 2 people
    And the host requires approval
    And "Ben" asks to join
    And the room is limited to 1 person
    When the host tries to let "Ben" in
    Then the host is told "The room is full. Raise the limit or remove someone first."
    And "Ben" is waiting for approval

  @FR-02.8 @AC-03
  Scenario: Rotating the invitation affects only new people
    Given "Ann" has joined
    When the host rotates the invitation
    Then the old invitation is refused
    And "Ann" can reconnect
    When "Ben" asks to join
    Then "Ben" is in the lobby
