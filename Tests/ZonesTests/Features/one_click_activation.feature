Feature: One-click activation from the thanks page
  The Mac that just bought a license should never retype it. The thanks
  page offers a zones://activate link the app answers, a copy button for
  everyone else, and the license pane picks a copied key off the
  clipboard by itself — and only a real key, never clipboard junk.

  Scenario: An activate link licenses the app without typing
    Given the app registered the zones URL scheme
    When an activate link with a key arrives
    Then the key activates against the store and is remembered
    And the user is told Zones is licensed

  Scenario: A malformed activate link changes nothing
    Given the app registered the zones URL scheme
    When a link without a usable key arrives
    Then no activation is attempted

  Scenario: An activate link whose key the store refuses says why
    Given the app registered the zones URL scheme
    When an activate link with a key the store refuses arrives
    Then the user is told the key was refused, with the store's reason

  Scenario: A key on the clipboard pre-fills the license field
    Given a license key on the clipboard
    When the license pane refreshes
    Then the key field is pre-filled

  Scenario: Clipboard junk never pre-fills
    Given ordinary text on the clipboard
    When the license pane refreshes
    Then the key field stays empty
