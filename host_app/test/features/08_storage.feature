Feature: Saving things on the host's phone
  Each module has its own durable storage. Guests have none.

  Background:
    Given an open room
    And "Ann" has joined
    And "Quiz" is running

  @FR-06.2 @FR-06.4 @AC-09
  Scenario: Saved documents survive a restart of the app
    When the module saves "film night" under "preset:1"
    And the app restarts
    And "Ben" has joined
    And "Quiz" is running
    Then the module can load "film night" from "preset:1"
    And the document carries schema version 2

  @FR-06.2
  Scenario: Listing and deleting documents
    Given the module saves "a" under "preset:1"
    And the module saves "b" under "other:1"
    Then listing "preset:" shows 1 document
    When the module deletes "preset:1"
    Then listing "preset:" shows 0 documents

  @FR-06.1
  Scenario: A module that declares no storage gets none
    Given "Ben" has joined
    When "Relay" is running
    And the module tries to save
    Then storage answers "not_declared"

  @FR-06.6 @FR-06.7
  Scenario: Oversized documents are refused and the old version survives
    Given the module saves "good" under "preset:1"
    When the module saves something enormous under "preset:1"
    Then storage answers "too_large"
    And the module can load "good" from "preset:1"

  @FR-06.8 @AC-08
  Scenario: Guests cannot reach storage
    Given the module saves "the answers" under "preset:1"
    When "Ann" sends the message "host.storage"
    Then "Ann" gets the error "unknown_type"

  @FR-06.8 @AC-08
  Scenario: A stored picture is visible only after the module shares it
    Given the module stores a picture as "cat"
    When "Ann" requests the picture "cat"
    Then the response is 404
    When the module shares the picture "cat"
    And "Ann" requests the picture "cat"
    Then the response is 200

  @FR-06.5
  Scenario: Ending the room keeps saved documents and nothing about people
    Given the module saves "film night" under "preset:1"
    When the host ends the room
    Then the phone's storage does not mention "Ann"
    And the phone's storage mentions "film night"
