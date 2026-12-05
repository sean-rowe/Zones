Feature: Revalidating a remembered license at launch
  A key activates once, online; the activation lives in the keychain and
  works offline from then on. At launch Zones asks the store whether it
  still stands, as Tack does, and only an explicit verdict from the store
  changes anything. Activating a key is covered by licensing_trial.feature.

  Scenario: A remembered activation works offline
    Given a remembered activation and a store that cannot be reached
    When the remembered activation is revalidated at launch
    Then the install stays licensed on the cached activation

  Scenario: A remembered activation the store still honours stays
    Given a remembered activation the store still honours
    When the remembered activation is revalidated at launch
    Then the install stays licensed on the cached activation

  Scenario: A license the store withdrew is dropped
    Given a remembered activation the store has withdrawn
    When the remembered activation is revalidated at launch
    Then the install is no longer licensed
    And the license pane and the status menu show the trial again

  Scenario: An install with no license asks the store nothing
    Given an install with no remembered activation
    When the remembered activation is revalidated at launch
    Then the store is not asked
