Feature: Refusing what should not be allowed
  Guests share a network with the host. The host's phone trusts none of them.

  Background:
    Given an open room
    And "Ann" has joined
    And "Quiz" is running

  @AC-13
  Scenario Outline: Broken messages are refused without harming anyone
    When a stranger connects and sends <message>
    Then the stranger is refused
    And "Ann" can still play

    Examples:
      | message             |
      | text that isn't JSON |
      | binary data         |
      | an oversized message |
      | the wrong protocol version |
      | an action before joining |
      | a made-up credential |

  @AC-13
  Scenario: Flooding gets a connection closed
    When "Ann" sends 500 messages at once
    Then "Ann" is disconnected

  @AC-13
  Scenario: A web page from elsewhere cannot open a connection
    When a page from "http://evil.example" tries to connect
    Then the connection is refused

  @AC-13
  Scenario: A disguised host name is refused
    When the join page is requested with the host name "evil.example"
    Then the response is 421

  @AC-13
  Scenario Outline: Only published files are served to guests
    When a guest requests "<path>"
    Then the response is refused

    Examples:
      | path                            |
      | /../../etc/passwd               |
      | /%2e%2e/%2e%2e/etc/passwd       |
      | /registry.json                  |
      | /h/anything/host.html           |
      | /m/guess/participant.html       |

  @AC-08
  Scenario Outline: Guests get a module's player files but not its host files
    When "Ann" requests the module file "<file>"
    Then the response is <status>

    Examples:
      | file             | status |
      | participant.html | 200    |
      | play/game.js     | 200    |
      | party-sdk.js     | 200    |
      | host.html        | 404    |
      | answers.json     | 404    |

  @AC-08 @AC-13
  Scenario: The host's interface is not available on the guest address
    When a guest tries the host module's address on the guest network
    Then the response is 404

  @AC-13
  Scenario: The host's interface needs this launch's own key
    When someone on the phone guesses a key for the host interface
    Then the response is 404

  Scenario: An invitation gives no one else's identity
    When a stranger tries to resume using the invitation secret
    Then the stranger is told "bad_credential"

  @NFR-08
  Scenario: The log contains no secrets or names
    Then the log mentions neither "Ann" nor any secret
