Feature: Workspace profiles
  A workspace profile remembers which layout each display uses and which
  app's window is in each zone, and puts all of it back in one step.

  Background:
    Given two displays side by side
    And the left display uses a 2-column layout and the right a 3-column layout

  # ZONES-274 (AC-1)
  Scenario: Saving captures each display's layout and the windows in its zones
    Given Terminal is snapped into zone 1 of the left display
    And Safari is snapped into zone 2 of the left display
    And Notes is snapped into zone 3 of the right display
    And Mail is open but was snapped under a layout the display no longer uses
    When I save the current workspace as "Coding"
    Then the "Coding" profile records the layout of both displays
    And it puts Terminal in zone 1 of the left display
    And it puts Safari in zone 2 of the left display
    And it puts Notes in zone 3 of the right display
    And it does not put Mail anywhere
    And it remembers each window's title

  # ZONES-275 (AC-2)
  Scenario: Restoring a profile from the menu moves its windows into their zones
    Given a saved "Coding" profile puts Terminal in zone 1 and Safari in zone 2 of the left display
    And the left display has since switched to another layout
    And Terminal and Safari are open somewhere else
    When I restore the "Coding" profile
    Then the left display uses the profile's layout again
    And Terminal fills zone 1 of the left display
    And Safari fills zone 2 of the left display
    And restoring took less than 300 ms

  # ZONES-275 (AC-2)
  Scenario: Restoring a profile by its shortcut
    Given a saved "Coding" profile puts Terminal in zone 1 and Safari in zone 2 of the left display
    And the "Coding" profile's shortcut is Control-Option-C
    And Terminal and Safari are open somewhere else
    When I press Control-Option-C
    Then Terminal fills zone 1 of the left display
    And Safari fills zone 2 of the left display

  # ZONES-275 (AC-2)
  Scenario: The window with the saved title is preferred
    Given a saved "Coding" profile puts the Safari window titled "Docs" in zone 2 of the left display
    And Safari has a window titled "News" in front of one titled "Docs"
    When I restore the "Coding" profile
    Then the Safari window titled "Docs" fills zone 2 of the left display
    And the Safari window titled "News" is not moved

  # ZONES-276 (AC-3)
  Scenario: Apps that are not open are skipped without disturbing the rest
    Given a saved "Coding" profile puts Terminal, Safari and Notes in zones 1, 2 and 3 of the right display
    And only Terminal and Safari are open
    And the "Coding" profile does not open missing apps
    When I restore the "Coding" profile
    Then Terminal fills zone 1 of the right display
    And Safari fills zone 2 of the right display
    And Notes is skipped
    And no app is opened

  # ZONES-276 (AC-3), with "Open missing apps" on
  Scenario: A missing app is opened and its window placed when the profile asks
    Given a saved "Coding" profile puts Terminal, Safari and Notes in zones 1, 2 and 3 of the right display
    And only Terminal and Safari are open
    And the "Coding" profile opens missing apps
    When I restore the "Coding" profile
    Then Notes is opened
    And when its window appears it fills zone 3 of the right display
