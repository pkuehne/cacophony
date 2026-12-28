Feature: Managing people
  The host stays in charge of the room, in the lobby and during activities.

  Background:
    Given an open room
    And "Ann" has joined
    And "Ben" has joined

  @FR-03.2 @AC-04
  Scenario: Renaming someone during an activity
    Given "Quiz" is running
    When the host renames "Ann" to "Annie"
    Then "Ann" is told the new name "Annie"
    And the module hears that "Annie" did "rename"

  @FR-03.2
  Scenario Outline: A rename must be a usable, unused name
    When the host renames "Ann" to "<name>"
    Then the host is told "<message>"

    Examples:
      | name | message                         |
      | ben  | Someone is already called ben.  |
      |      | Names need 1 to 24 characters.  |

  Scenario: Changing only the case of someone's own name is fine
    When the host renames "Ann" to "ANN"
    Then "Ann" is told the new name "ANN"

  @FR-03.3 @AC-04
  Scenario: Removing someone during an activity
    Given "Quiz" is running
    When the host removes "Ann"
    Then "Ann" is told "removed"
    And the module hears that "Ann" did "remove"
    And "Ann" cannot come back with the old credential
    And "Ben" is in the activity

  @FR-03.3
  Scenario: Removal is not a ban
    When the host removes "Ann"
    And "Ann" asks to join
    Then "Ann" is in the lobby
    And "Ann" has a new identity

  Scenario: Someone leaves by choice
    When "Ann" leaves
    Then there is 1 person in the room

  @FR-03.6 @AC-13
  Scenario Outline: Guests cannot administer the room
    When "Ann" sends the message "<type>"
    Then "Ann" gets the error "unknown_type"
    And there are 2 people in the room

    Examples:
      | type            |
      | host.remove     |
      | session.end     |
      | activity.start  |
      | host.broadcast  |
