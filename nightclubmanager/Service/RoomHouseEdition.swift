import Foundation

extension RoomCueDeck {
    static let houseEdition = RoomCueDeck(
        version: 1,
        edition: "House edition 01",
        cards: [
            RoomCueCard(
                id: "floor-sightlines", shelf: .floor,
                title: "Walk the room",
                lead: "Read the dance floor from a guest’s eye line before committing to the layout.", moment: "Before doors",
                cues: [
                    "Stand in the entry and find the booth, the bar and the route back out. Note which point disappears behind the décor.",
                    "Walk the route between the floor and the quiet area with a teammate coming the other way. Move the piece that forces either person to stop.",
                    "Stand at the edge of the floor while the planned light look is on. Check that the host can read both the entry line and the room.",
                    "Brief the floor lead on the one place that will need another look when the room fills.",
                ]
            ),
            RoomCueCard(
                id: "door-first-wave", shelf: .doors,
                title: "Catch the first wave",
                lead: "Give the entrance team one repeatable handoff for a rush of arrivals.", moment: "First arrivals",
                cues: [
                    "Choose a place for a greeter before guests reach the check-in point.",
                    "Give the greeter a short welcome and the route for guests who need extra time at the desk.",
                    "Have one teammate enter as a guest. Time the path from joining the line to stepping inside.",
                    "Agree on who calls for another check-in position if the line stops advancing.",
                ]
            ),
            RoomCueCard(
                id: "booth-change", shelf: .sound,
                title: "Pass the booth",
                lead: "Prepare the two minutes where the outgoing set becomes the incoming set.", moment: "Before a set change",
                cues: [
                    "Write the outgoing track window and the incoming artist’s first cue on the same running sheet.",
                    "Ask both performers to identify which input is live and which one the incoming performer will use.",
                    "Agree on one visible hand signal for the handover and put a floor lead where they can see it.",
                    "Confirm the incoming performer is audible in the room before the outgoing performer packs away.",
                ]
            ),
            RoomCueCard(
                id: "bar-first-round", shelf: .bar,
                title: "Set the first round",
                lead: "Arrange the counter around the drinks you expect during the opening rush.", moment: "Bar setup",
                cues: [
                    "Pick the two drinks the opening team expects to serve most and stage their shared supplies together.",
                    "Walk a guest’s path from ordering to collection and move any sign that points them back into the queue.",
                    "Ask the barback to perform a refill while the bartender completes a test order.",
                    "Confirm water is visible from the guest side and that the floor team knows where to direct people.",
                ]
            ),
            RoomCueCard(
                id: "crew-brief", shelf: .crew,
                title: "Give the five-point brief",
                lead: "Make the room setup, timing and shift responsibilities easy to repeat back.", moment: "Crew call",
                cues: [
                    "Name the shift lead and identify the first contact at the door, booth, floor and bar.",
                    "Read out doors, peak arrival, headline handover and final service times.",
                    "Physically point out the guest assistance point and the area reserved for breaks.",
                    "Ask each lead to repeat their first action and name the teammate who will cover their break.",
                ]
            ),
            RoomCueCard(
                id: "close-handoff", shelf: .close,
                title: "Write the handback",
                lead: "Leave the next shift a useful room history while the night is still fresh.", moment: "After close",
                cues: [
                    "Record the time the final guests left and the time the crew finished the reset.",
                    "Ask each lead for one delay and the action that resolved it.",
                    "List any item left out of service and who has taken responsibility for follow-up.",
                    "Choose one specific adjustment to rehearse before the next event.",
                ]
            ),
            RoomCueCard(
                id: "floor-quiet", shelf: .floor,
                title: "Build a quieter edge",
                lead: "Use a displacement check to plan somewhere guests can pause.", moment: "Floor setup",
                cues: [
                    "Choose a resting area with a straightforward return route to the main room.",
                    "Sit where a guest would sit and try a short conversation during the sound check.",
                    "Trace the route to water without cutting through the center of the dance floor.",
                    "Ask the host to describe the route in one sentence from the entrance.",
                ]
            ),
            RoomCueCard(
                id: "sound-warmup", shelf: .sound,
                title: "Shape the warm-up",
                lead: "Connect the first selections to expected arrival patterns.", moment: "Programming",
                cues: [
                    "Choose an opening texture that fits a lightly occupied room.",
                    "Write a musical cue for the point when guests start to gather on the dance floor.",
                    "Agree on an alternate direction if arrivals are later than planned.",
                    "Tell the next performer what energy and tempo the opening set intends to leave them.",
                ]
            ),
            RoomCueCard(
                id: "door-return", shelf: .doors,
                title: "Separate return traffic",
                lead: "Rehearse outbound and returning movements before the entry line forms.", moment: "Door briefing",
                cues: [
                    "Identify the point where returning guests would meet first-time arrivals.",
                    "Ask the shift lead to explain the venue’s intended return procedure in one short sentence.",
                    "Have two staff members walk the two routes at the same time and note any crossing.",
                    "Brief the greeter on where to direct guests with questions so check-in can continue.",
                ]
            ),
            RoomCueCard(
                id: "bar-soft", shelf: .bar,
                title: "Put soft drinks in reach",
                lead: "Give alcohol-free choices the same visibility as the main menu.", moment: "Menu rehearsal",
                cues: [
                    "Choose the first alcohol-free drink the team will offer and place its name on the guest-facing menu.",
                    "Prepare a practice order during the bar setup and time the full handoff.",
                    "Check that the glassware and ingredients can be reached from the opening station.",
                    "Tell the floor team where water can be collected during the busiest part of the night.",
                ]
            ),
            RoomCueCard(
                id: "crew-relief", shelf: .crew,
                title: "Cover the relief window",
                lead: "Rehearse one break without leaving a post unattended.", moment: "Shift planning",
                cues: [
                    "Put the first two break windows on the running sheet away from the busiest expected arrival period.",
                    "Name the relief person for each post and confirm how to reach them.",
                    "Walk the relief person through one ordinary request at the post they will cover.",
                    "Agree how the returning team member confirms that the handover is complete.",
                ]
            ),
            RoomCueCard(
                id: "close-lost", shelf: .close,
                title: "Handle found belongings",
                lead: "Give the close team a consistent path for an item found after last entry.", moment: "Reset",
                cues: [
                    "Identify the shift lead responsible for found items at close.",
                    "Walk the seating, cloak area and booth perimeter with a second team member.",
                    "Use the venue’s established secure handover point for anything found.",
                    "Tell the next shift who holds the handover record.",
                ]
            ),
            RoomCueCard(
                id: "floor-light", shelf: .floor,
                title: "Cue the room look",
                lead: "Test the transition from arrival lighting to the main floor scene.", moment: "Lighting rehearsal",
                cues: [
                    "Select the opening look and view it from the entry as well as the dance floor.",
                    "Swap to the main scene while a teammate walks the bar route and reads the directional signs.",
                    "Choose a visual signal from the booth for the scene change.",
                    "Assign one operator to restore the previous scene if the program runs early.",
                ]
            ),
            RoomCueCard(
                id: "sound-guest", shelf: .sound,
                title: "Receive a guest artist",
                lead: "Prepare a short arrival route and a clear point of contact for a visiting performer.", moment: "Artist arrival",
                cues: [
                    "Mark the artist’s arrival, check-in contact and first stage time on the running sheet.",
                    "Walk the route from the arrival point to the booth with the person collecting the artist.",
                    "Confirm the input and monitoring choice during sound check.",
                    "Agree who tells the door and floor leads if the set is moved.",
                ]
            ),
            RoomCueCard(
                id: "door-time", shelf: .doors,
                title: "Sample the entry wait",
                lead: "Turn one observed delay into a concrete door adjustment.", moment: "During admissions",
                cues: [
                    "Choose a visible point where the line begins and a second point just inside check-in.",
                    "Observe the elapsed time for one guest between the two points without recording their identity.",
                    "Note whether the delay happened at greeting, check-in or the move into the room.",
                    "Change one handoff, then repeat the same observation to compare like with like.",
                ]
            ),
            RoomCueCard(
                id: "bar-refill", shelf: .bar,
                title: "Rehearse the restock",
                lead: "Find the supply route that still works when the counter is busy.", moment: "Service rehearsal",
                cues: [
                    "Choose the supply likely to need the first refill and identify where the reserve sits.",
                    "Have the barback carry a practice refill while another teammate works the service station.",
                    "Move the holding point if the route crosses guest collection.",
                    "Choose a stock signal the bartender can use without leaving the station.",
                ]
            ),
            RoomCueCard(
                id: "crew-radio", shelf: .crew,
                title: "Make the contact chain",
                lead: "Check that the right lead hears a short message from every work area.", moment: "Crew call",
                cues: [
                    "Name one contact for each active room, the entrance and the bar.",
                    "Have each lead send a short check from the position they will actually work.",
                    "Choose a fallback meeting point for a missed message.",
                    "Repeat a mock timing change and ask each affected lead to acknowledge it.",
                ]
            ),
            RoomCueCard(
                id: "close-soften", shelf: .close,
                title: "Ease the last transition",
                lead: "Coordinate the final track, service cue and guest departure.", moment: "Final half hour",
                cues: [
                    "Confirm the last track window with the booth and the final service cue with the bar.",
                    "Name the person who will call the change to the floor and the entry team.",
                    "Walk the route from the floor to coat collection and the exit before the final track.",
                    "After the room clears, note which transition created the longest pause.",
                ]
            ),
            RoomCueCard(
                id: "floor-second", shelf: .floor,
                title: "Open the second room",
                lead: "Prepare a new area so staff can receive guests as soon as the route opens.", moment: "Zone opening",
                cues: [
                    "Give the new room a named lead and a clear guest purpose.",
                    "Walk in from the main floor and place the directional cue at the first uncertain turn.",
                    "Check that the opening team can contact the main floor from its working position.",
                    "Agree who gives the signal to start admitting guests to the new space.",
                ]
            ),
            RoomCueCard(
                id: "sound-theme", shelf: .sound,
                title: "Program a theme night",
                lead: "Translate a visual theme into an audible arc for the evening.", moment: "Lineup planning",
                cues: [
                    "Choose one description of the atmosphere for arrivals and another for the headline set.",
                    "Select a warm-up, a bridge and a peak musical direction that connect those two descriptions.",
                    "Mark the handover that needs the biggest change in energy.",
                    "Ask the performers on either side of that handover to agree on their shared cue.",
                ]
            ),
            RoomCueCard(
                id: "door-directions", shelf: .doors,
                title: "Simplify the first turn",
                lead: "Give newly admitted guests a confident route into the venue.", moment: "Guest arrival",
                cues: [
                    "Enter the room from check-in and stop at the first point where the route splits.",
                    "Identify the most common destination at that point and make its direction visible.",
                    "Have a teammate find the floor, water and toilets using only the visible directions.",
                    "Give the greeter a brief alternative for anyone who needs a quieter route.",
                ]
            ),
            RoomCueCard(
                id: "bar-queue", shelf: .bar,
                title: "Split order and pickup",
                lead: "Test a counter layout that separates waiting from collecting.", moment: "Peak service",
                cues: [
                    "Mark where an order begins and where the finished drink changes hands.",
                    "Run two practice orders with one person already waiting to collect.",
                    "Observe whether the second arrival blocks the first person’s path away.",
                    "Place the direction cue where the guest makes the choice to queue.",
                ]
            ),
            RoomCueCard(
                id: "crew-rover", shelf: .crew,
                title: "Give the rover a route",
                lead: "Make a floating staff position useful during the busiest part of the night.", moment: "Peak coverage",
                cues: [
                    "Choose the three locations the rover should visit on a regular circuit.",
                    "Walk the circuit once at a normal pace and note the longest gap between staffed points.",
                    "Give the rover one observable sign to report from each location.",
                    "Tell the fixed-post leads who can cover the circuit when the rover is called away.",
                ]
            ),
            RoomCueCard(
                id: "close-floor", shelf: .close,
                title: "Return the floor to baseline",
                lead: "Make the room ready for the next layout while keeping track of moved pieces.", moment: "Room reset",
                cues: [
                    "Use the opening layout to identify borrowed furniture and temporary signs.",
                    "Assign a return location and owner for each group of items.",
                    "Walk the floor once the pieces have been moved and note what still needs attention.",
                    "Have the oncoming lead confirm where the room record and outstanding actions are kept.",
                ]
            ),
        ]
    )
}
