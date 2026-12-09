import Foundation

// All the newsprint: city stories (half true), price events and the ticker headlines.

enum StoryKind: String, Codable, Sendable { case shortage, collapse, crackdown }

struct StoryTemplate: Sendable {
    let kind: StoryKind
    let text: String
}

struct PriceEventTemplate: Sendable {
    let title: String
    let text: String
    let good: String
    let pct: Int
    let days: Int
}

enum Press {
    static let stories: [StoryTemplate] = [
        .init(kind: .shortage, text: "A hen party in {city} has mistaken {drug} for table decorations. Dealers expect demand to climb tomorrow."),
        .init(kind: .collapse, text: "A delivery driver in {city} has taken three crates of {drug} to the wrong Premier Inn. Street prices may fall tomorrow."),
        .init(kind: .crackdown, text: "Police in {city} ordered extra evidence bags after somebody labelled a van “Definitely Not {drug}”. Expect attention tomorrow."),
        .init(kind: .shortage, text: "A wedding in {city} has booked a DJ, a magician and rather too much {drug}. Demand could jump tomorrow."),
        .init(kind: .collapse, text: "A dog walker found {drug} scattered across {city}; half the city is pretending not to notice. Prices may sink tomorrow."),
        .init(kind: .crackdown, text: "Officers in {city} are practising suspiciously cheerful stop-and-search drills. Travel light tomorrow."),
        .init(kind: .shortage, text: "A stag do in {city} bought the wrong kind of party bags. {drug} supply may tighten tomorrow."),
        .init(kind: .collapse, text: "A bargain shipment of {drug} is circling {city} because the driver refuses to ask directions. Prices could tumble tomorrow."),
        .init(kind: .crackdown, text: "A local paper in {city} printed a map of the quietest alleys. Police bought every copy. A crackdown may follow tomorrow."),
        .init(kind: .shortage, text: "Someone in {city} has launched an “artisan” {drug} subscription box. Demand may rise tomorrow."),
    ]

    static let events: [PriceEventTemplate] = [
        .init(title: "Rats in the Shrooms", text: "A dealer’s lock-up had a rat problem. The rats got into a batch of mushrooms and are now apparently having the best night of their lives.", good: "Mushrooms", pct: 35, days: 2),
        .init(title: "Warehouse Raid", text: "Police hit a local storage unit after someone labelled the boxes “definitely not drugs”. Subtle.", good: "Cocaine", pct: 45, days: 3),
        .init(title: "Sniffer Dog Sweep", text: "Sniffer dogs were brought into the festival site. Half the crowd suddenly remembered they left something in the car.", good: "Ecstasy", pct: 30, days: 2),
        .init(title: "Dodgy Batch Warning", text: "Word is there’s a bad batch going round. Nobody knows who made it, but everyone agrees they should probably stop.", good: "Heroin", pct: 25, days: 2),
        .init(title: "Supplier Van Clamped", text: "A supplier’s van was clamped outside a kebab shop. Stock is trapped, driver is fuming, prices are climbing.", good: "Pot", pct: 20, days: 1),
        .init(title: "Customs Got Lucky", text: "Customs opened the one crate everyone hoped they wouldn’t. Apparently “ceramic plant pots” was not convincing.", good: "Cocaine", pct: 50, days: 3),
        .init(title: "Mouldy Stash", text: "Someone stored a big stash in a damp garage. It now smells like a wet dog in a compost bin.", good: "Pot", pct: 25, days: 2),
        .init(title: "Dealer Panic", text: "A paranoid dealer flushed half his stock after seeing a police car. It was just parked outside Greggs.", good: "Kat", pct: 35, days: 2),
        .init(title: "Boat Delay", text: "A shipment is stuck offshore because the skipper got lost, seasick, and emotionally overwhelmed.", good: "Cocaine", pct: 40, days: 2),
        .init(title: "Loose Lips", text: "Someone bragged too loudly in the pub. Everyone is suddenly “just here for a quiet pint”.", good: "Ecstasy", pct: 25, days: 2),
        .init(title: "Overstocked Dealer", text: "A local dealer bought too much stock and needs cash fast. Classic business planning.", good: "Pot", pct: -25, days: 1),
        .init(title: "Festival Drop-Off", text: "A festival supplier overestimated demand after half the crowd spent their money on £14 noodles.", good: "Ecstasy", pct: -30, days: 2),
        .init(title: "Lucky Dock Arrival", text: "A shipment landed clean after customs got distracted by a bloke importing 400 fake designer belts.", good: "Cocaine", pct: -35, days: 2),
        .init(title: "Student Loan Day", text: "Students are buying everything in sight, but one supplier has flooded the market early to get ahead.", good: "Kat", pct: -20, days: 1),
        .init(title: "Grow House Harvest", text: "A grow house had a bumper crop. The neighbours thought the electric bill was just “one of those things”.", good: "Pot", pct: -30, days: 3),
        .init(title: "Quiet Police Week", text: "Police are busy with town centre chaos, leaving dealers unusually relaxed and weirdly confident.", good: "Mushrooms", pct: -20, days: 2),
        .init(title: "Bad Weather, Big Supply", text: "Rain ruined the weekend trade. Dealers are stuck with stock and blaming the Met Office like everyone else.", good: "Ecstasy", pct: -25, days: 1),
        .init(title: "Supplier Clearance", text: "A supplier is clearing stock before disappearing to Spain for “personal reasons”.", good: "Heroin", pct: -30, days: 2),
        .init(title: "Wrong Delivery Address", text: "A bulk order went to the wrong flat. The new “owner” is selling cheap before anyone asks questions.", good: "Cocaine", pct: -25, days: 1),
        .init(title: "Market Flood", text: "Too many dealers turned up with the same product. Everyone is undercutting each other and calling it strategy.", good: "Pot", pct: -35, days: 2),
        // Rebalance: a few events for goods the original table never touched.
        .init(title: "Lab Fire", text: "A kitchen chemist in a rented semi set fire to the curtains, the kitchen and his career.", good: "Ice", pct: 40, days: 2),
        .init(title: "Pharmacy Audit", text: "A hospital audit found the morphine cupboard “mostly vibes”. Supply has dried up overnight.", good: "Morphine", pct: 35, days: 2),
        .init(title: "Gap Year Returns", text: "A minibus of gap-year students came home with rucksacks that rattle. Nobody is asking.", good: "LSD", pct: -30, days: 2),
        .init(title: "Gym Season", text: "January gym memberships have created sudden, inexplicable demand for staying awake.", good: "Speed", pct: 30, days: 2),
    ]

    static let headlines: [String: [String]] = [
        "London": ["POLICE RAID STORAGE UNITS AFTER NEIGHBOURS REPORT “TOO MANY MEN WITH SPORTS BAGS”", "CLUB NIGHT CANCELLED AFTER DJ FORGETS USB AND EVERYONE BLAMES SECURITY", "SNIFFER DOG RETIRES EARLY AFTER “VERY CONFUSING” NIGHT IN SOHO", "FESTIVAL CROWD SPENDS MORE ON CHIPS THAN PILLS"],
        "Manchester": ["WAREHOUSE PARTY SHUT DOWN AFTER SOMEONE INVITES THEIR ENTIRE CONTACT LIST", "POLICE PRESENCE UP AFTER DEALERS START USING BRANDED HOODIES", "STUDENTS DECLARE THEMSELVES “ABSOLUTELY FINE”", "LOCAL DEALER LOSES STASH AFTER HIDING IT “SOMEWHERE SAFE”"],
        "Birmingham": ["CUSTOMS TIP-OFF SENDS DEALERS INTO PANIC, MOSTLY VIA BADLY SPELLED GROUP CHATS", "MAIN SUPPLIER STUCK ON THE M6", "POLICE HELICOPTER SPOTTED, HALF THE CITY SUDDENLY “JUST OUT FOR MILK”", "TWO CREWS ACCIDENTALLY ORDER THE SAME PRODUCT"],
        "Liverpool": ["NEW SHIPMENT LANDED WITHOUT ANYONE FALLING IN THE MERSEY", "SUSPECT HIDES STASH IN DOG FOOD BAG, DOG UNIMPRESSED", "EVERYONE CLAIMS THEY’RE ONLY HAVING “A QUIET ONE”", "FAKE PRODUCT DESCRIBED AS “MAINLY DISAPPOINTMENT”"],
        "Leeds": ["LOAN PAYMENTS HIT ACCOUNTS AND COMMON SENSE LEAVES", "DEALER ORDERS DOUBLE AND CALLS IT “EXPANSION”", "COURIER LOST, REFUSES TO ASK FOR DIRECTIONS", "DOORMAN FINDS STASH IN A TUB OF HAIR GEL"],
        "Newcastle": ["BIGG MARKET GETS LOUD, THEN SUDDENLY QUIET WHEN THE VAN DOORS OPEN", "COURIER BLAMES THE TYNE, SATNAV AND SOCIETY", "DEALER USES SAME PUFFER JACKET FOR EVERY DROP", "CLUBBERS PROMISE A SMALL ONE, IMMEDIATELY RUIN PLAN"],
        "Bristol": ["THREE PEOPLE WITH DREADLOCKS DECLARE IT “BASICALLY SUMMER”", "LOCK-UP FLOODS AND EVERYTHING STARTS GROWING SOMETHING ELSE", "TIP-OFF FROM AN OVERCONFIDENT TAXI DRIVER", "NEW SUPPLIER ARRIVING BY VAN, BOAT, OR POSSIBLY JUST VIBES"],
        "Cardiff": ["FANS PROMISE THEY’RE “JUST OUT FOR THE RUGBY”", "DEALER USES SAME BENCH FOR EVERY MEET", "SUPPLIER HIDES GOODS TOO WELL AND FORGETS WHERE", "CLUB RAID FINDS THREE LOST PHONES AND A MAN ASLEEP IN A TOILET"],
        "Glasgow": ["OFFICERS ARGUE OVER WHICH CLOSE IS THE RIGHT CLOSE", "SOMEONE SAYS “WE’LL JUST HAVE ONE”", "PRODUCT DESCRIBED AS “A PURE LIBERTY”", "BAGGIE FOUND IN A PIE WRAPPER"],
        "Edinburgh": ["FESTIVAL CROWD PRETENDS THIS IS CULTURAL", "TOURIST DESCRIBES “A VERY QUIET FIREWORK”", "OLD TOWN LOCK-UP RAIDED AFTER “ODD BAGPIPE HOURS”", "CLEAN SHIPMENT BY TRAIN SENDS DEALERS INTO A POLITE PANIC"],
        "Aberdeen": ["DEALERS BLAME THE WIND LIKE IT HAS A PERSONAL AGENDA", "POLICE RAID WRONG LOCK-UP, FIND THREE TYRES AND A VERY ANGRY CAT", "COURIER DECIDES THE A90 IS “NOT FOR HIM TODAY”", "VAN FAILS ANOTHER MOT"],
        "Belfast": ["GROUP CHAT LEAKS TO THE WORLD’S NOSIEST COUSIN", "FRESH STOCK ENTERS QUIETLY FOR ONCE", "EVERYONE NOW SEARCHING A SHED", "“ONE QUICK PINT” BECOMES A CIVIC EVENT"],
        "Dublin": ["TEMPLE BAR PRICES OUTRUN COMMON SENSE", "CUSTOMS CHASE A LAD WITH FAKE WATCHES", "DEALER STARTS TAKING VOICE NOTES IN PUBLIC", "BAGGIE FOUND IN A PHONE CASE WITH NO PHONE"],
        "Cork": ["NOBODY CAN AGREE WHO LANDED WHAT", "SUPPLIER CALLS OVERSTOCK “A STRATEGIC POSITION”", "COURIER PARKS OUTSIDE THE SAME CHIPPER THREE TIMES", "ONE LAD ON A BIKE WITH TERRIBLE JUDGEMENT"],
    ]

    static let friendGifts = [
        "An old mate from school turns up, says “don’t ask”, and leaves {qty} {drug} on the table.",
        "A cousin you forgot you had is “clearing out the loft”. You inherit {qty} {drug}.",
        "Someone owes you a favour and pays it back in {drug}. {qty} of them.",
    ]

    static let deaths = [
        "Found face down in a canal, still clutching a receipt for a sports bag.",
        "The last thing anyone heard was “I know a shortcut.”",
        "Gone. The pigeons in the square were the only witnesses, and they’re not talking.",
    ]

    /// Local voice for NOIRNET's first line, by city.
    static let cityVoice: [String: [String]] = [
        "London": ["Alright, geezer. Market’s heaving and the Old Bill are proper on one round Zone 1.",
                   "Big smoke, big money. Mind the gap, mind the coppers, mind your pockets."],
        "Manchester": ["Now then, our kid. It’s mint out there if you keep your head down. Bring a brolly.",
                       "Mad for it in town tonight. Don’t be a melt with the Old Bill about."],
        "Birmingham": ["Ow am ya, bab? Traffic on the M6 is chocka, so stock’s moving slow.",
                       "Tara-a-bit to anyone who got nicked last night. The rest of yer, crack on."],
        "Liverpool": ["Alright, la. Docks are boss tonight. Don’t be a divvy and get clocked.",
                      "Sound, lad. Scousers are buying; keep it on the down-low."],
        "Leeds": ["Ey up. Weather’s grim, market’s not. Don’t get mardy if prices shift.",
                  "Reyt busy tonight. Keep tha’ wits about thee."],
        "Newcastle": ["Howay, pet. Toon’s mint tonight, but the polis are clocking every corner.",
                      "Why aye, it’s heaving. Divvent be daft with your stash."],
        "Bristol": ["Alright, my lover. Gert busy tonight, proper lush money if you’re careful.",
                    "Cheers drive. Punters are buying all over; don’t get caught out, my babber."],
        "Cardiff": ["Alright, butt? Tidy few quid to be made tonight if you’re not twp about it.",
                    "Now in a minute, but… the heddlu are watching the bus station. Be careful, love."],
        "Glasgow": ["Awrite, pal. It’s pure baltic but the market’s roastin’. Don’t get huckled.",
                    "Gonnae keep the heid tonight. Polis are everywhere, nae messin’."],
        "Edinburgh": ["Aye, it’s dreich. Tourists are buying anything with a tartan on it, including yours.",
                      "Festival crowd’s in. Keep the heid and dinnae get greedy."],
        "Aberdeen": ["Fit like? Loons and quines are spending oil money. Watch yersel.",
                     "Aye, it’s blowin’ a hoolie. Fair few buyers about though."],
        "Belfast": ["Bout ye? Market’s wee bit mental the night. Don’t be an eejit.",
                    "What’s the craic? Peelers are out in force, so mind yerself, big lad."],
        "Dublin": ["Howya. Grand night for it, but the guards are sniffin’ round Temple Bar.",
                   "Story, bud? Deadly money about. Don’t be a gobshite and get caught."],
        "Cork": ["Ah, how’s it goin’, boy? Langers everywhere tonight, cash in their pockets.",
                 "The real capital’s buzzin’. Keep the head, like."],
    ]

    static let lenderQuips: [String: [String]] = [
        "Spammer": [
            "“{amount}. Lovely. I’ve written your name in my little book. In pen.”",
            "“Day {day}, sunshine. I’d hate for your fingers to become a talking point.”",
            "“Pleasure doing business. I hope it stays a pleasure. For you, mainly.”",
            "“No rush. Well, a bit of a rush. Day {day}. I’ve got a box for fingers, you know.”",
        ],
        "Tommy": [
            "“Sorted, chief. Day {day}. The dog remembers faces.”",
            "“{amount}, no paperwork. Paperwork’s for people who pay back late. Don’t be paperwork.”",
            "“I trust you, chief. The dog doesn’t, but I do.”",
            "“Day {day}. Not day {day} and a bit. Day {day}.”",
        ],
        "Smudger": [
            "He nods once, writes something down, and underlines it twice.",
            "“Day {day}.” He doesn’t say anything else. He doesn’t need to.",
            "“Interest is a kind of weather. You don’t want to be out in it.”",
            "He shakes your hand slightly too long, then smiles slightly too little.",
        ],
        "Bazzer": [
            "“Easy, mate. Three days. I count Sundays twice, mind.”",
            "“{amount}! Party! Day {day}, or I bring the party round yours.”",
            "“Mates rates, mate. Mates who don’t pay become former mates. Former everything.”",
            "“My nan used to say a debt is a promise. She also broke a man’s jaw over £40.”",
        ],
        "Griff": [
            "“Day {day}. Bring it in a bag. Not a carrier bag. A proper bag.”",
            "He counts the money out slowly, the way a dentist counts teeth.",
            "“You’ll pay. Everyone pays. Some of them still have both knees.”",
            "“If you’re thinking of leaving the country, I’ve got cousins in all of them.”",
        ],
    ]

    /// What callers open with, by caller (0 Simon, 1 Lucy, 2 Pete, 3 unknown).
    static let callOpeners: [[String]] = [
        ["“It’s Simon. Don’t hang up. Please. I’ve got something and I’ve got a parking fine.”",
         "“Are you alone? Good. I’m not. Long story. Listen, I’ve got a tip.”",
         "“Simon here. I’m calling from a phone box. Do you know how hard those are to find?”"],
        ["“Babe, it’s Lucy. You will not BELIEVE what I heard in the queue at Greggs.”",
         "“Lucy. Quick one. Well, not quick, I never am. But it’s good.”",
         "“I shouldn’t be telling you this. I’ve told four people already, but still.”"],
        ["“Pete. I don’t ring people. I’m ringing you. Think about that.”",
         "“Pete. Don’t say my name on this line. Yes, I just did. Listen.”",
         "“It’s Pete. Rent’s due, so you’re getting mates’ rates. Once.”"],
        ["Heavy breathing, then: “You’re the one moving stock in town, yeah? I’ve got something.”",
         "“Wrong number. Unless you want a tip. Then it’s the right number.”",
         "A voice run through a toy voice-changer: “I KNOW THINGS.” Then, normally: “Sorry, it’s stuck.”"],
    ]

    /// Whoever's saved in your burner under a name that made sense at 3am. They ring instead of an unknown number.
    static let randomContacts: [(name: String, tag: String, line: String)] = [
        ("Kebab Kev", "SAVED CONTACT", "“Kev. I’m on a break. Garlic sauce everywhere. Listen, I heard something over the counter.”"),
        ("Dave DO NOT ANSWER", "SAVED CONTACT", "“Before you hang up, I’ve changed. Mostly. Also I’ve got a tip.”"),
        ("Gaz (Van)", "SAVED CONTACT", "“Gaz. Van’s fixed. Sort of. Anyway, I drove past something interesting.”"),
        ("Big Sue Chippy", "SAVED CONTACT", "“Sue. I hear everything over that fryer, love. Everything.”"),
        ("Mum (Not Mum)", "SAVED CONTACT", "“It’s your mother. Not really. Saved it like that for the coppers. Clever, eh?”"),
        ("Tommy Two Phones", "SAVED CONTACT", "“Tommy. Ringing from the other phone. The first phone’s busy. Long story.”"),
        ("Dentist", "SAVED CONTACT", "“This is your dentist. You’re overdue a check-up. And I’ve got a tip that isn’t about teeth.”"),
        ("Lenny Lanyard", "SAVED CONTACT", "“Len. I’ve still got my lanyard from the council. Gets me in places. Listen.”"),
        ("Auntie Pat (Bingo)", "SAVED CONTACT", "“Two fat ladies, eighty-eight. That’s not code, I’m at bingo. But I do have something.”"),
        ("Scaffold Steve", "SAVED CONTACT", "“Steve. I’m forty foot up and I can see everything from here. Everything.”"),
        ("Pizza Guy", "SAVED CONTACT", "“Your pizza’s not coming. But this is better than pizza. Probably.”"),
        ("Craig From The Gym", "SAVED CONTACT", "“Craig. Leg day. Can’t feel anything. Heard something in the changing rooms.”"),
        ("Wrong Number Wendy", "SAVED CONTACT", "“Is that Barry? No? Well, while I’ve got you…”"),
        ("Taxi Tariq", "SAVED CONTACT", "“Tariq. People talk in the back of a cab like I’m not there. I’m always there.”"),
        ("Do Not Lend Money", "SAVED CONTACT", "“Don’t start. I’m not after money. I’m offering a tip. For money.”"),
        ("The Plumber", "SAVED CONTACT", "“It’s the plumber. I’ve been under a lot of sinks this week, if you catch my drift.”"),
        ("Ex (Ignore)", "SAVED CONTACT", "“Don’t hang up. This isn’t about us. It’s about money. Which was always the problem.”"),
        ("Bouncer Bez", "SAVED CONTACT", "“Bez. Door’s quiet. Heard a lot in the queue though.”"),
        ("Granny Smith", "SAVED CONTACT", "“Hello dear. Bridge club has been very informative this week.”"),
        ("Window Cleaner", "SAVED CONTACT", "“I clean windows. I see through windows. That’s the whole point of windows.”"),
        ("Postie Phil", "SAVED CONTACT", "“Phil. Some parcels this week rattled. Some rattled a LOT.”"),
        ("Uncle Tony ‘Business’", "SAVED CONTACT", "“Tony. Don’t ask what kind of business. Ask what kind of tip.”"),
        ("Car Wash Carl", "SAVED CONTACT", "“Carl. Hand wash, eight quid. Tips, a bit more. Listen.”"),
        ("Mystic Meg (Sort Of)", "SAVED CONTACT", "“I see… a price. Going up. Or down. The crystal’s cracked. Pay me and I’ll be more specific.”"),
        ("Brian Burner #4", "SAVED CONTACT", "“Brian. Burner number four. Three’s in the canal. Anyway.”"),
        ("Landlord (Avoid)", "SAVED CONTACT", "“Not about the rent. Well, a bit about the rent. Mostly a tip.”"),
        ("Ice Cream Van", "SAVED CONTACT", "“The chimes are a cover. Everyone knows the chimes are a cover.”"),
        ("Psychic Sandra", "SAVED CONTACT", "“I knew you’d answer. I also know where the money’s going tomorrow.”"),
    ]

    /// A contact whose last tip came good. They know it, and the price has gone up.
    static let contactSmug = [
        "“{who} again. Told you, didn’t I? Called it. Price has gone up, mind. Success costs.”",
        "“It’s {who}. You’re welcome for last time. This one’s even better. Costs a bit more, obviously.”",
        "“{who}. Two words: called it. Three more: pay me extra.”",
        "“{who} here. I’ve started a little notebook of how right I am. You’re on page one.”",
    ]

    /// A contact whose last tip was rubbish, trying to win you back cheap.
    static let contactSorry = [
        "“{who}. About last time… let’s not. This one’s solid. Half price, as a gesture.”",
        "“It’s {who}. I know, I know. My cousin got the day wrong. This one I checked myself.”",
        "“{who}. Don’t hang up. I owe you one, so this one’s cheap. Mates’ rates. Sorry rates.”",
        "“{who} here. Look, everyone has an off day. Mine was the day I rang you. Hear me out.”",
    ]

    /// A contact you stiffed. Cash up front, and the tone has changed.
    static let contactBitter = [
        "“{who}. Yeah, me. You still owe me. So this one’s double, and you pay first.”",
        "“It’s {who}. I’ve got something, and you’ve got a debt. Money first this time.”",
        "“{who}. I nearly didn’t ring. Then I remembered I need the money you never paid me.”",
        "“{who} here. My mum says I shouldn’t talk to you. My landlord says I should. Double, up front.”",
    ]

    /// A contact you've paid before and who's had no reason to complain.
    static let contactRegular = [
        "“{who}. Our usual arrangement? Good. I’ve got one for you.”",
        "“It’s {who}. You’re a good customer, so you hear it first.”",
        "“{who}. My favourite client. Well, my only paying client. Listen.”",
    ]

    /// The rival introduces themselves.
    static let rivalCards = [
        "A wreath turns up at your door. The card reads: “Early days. — {rival}.” Nobody has died. Yet.",
        "Someone has keyed a message into your car: “{rival} SAYS HELLO.” The spelling is perfect, which is somehow worse.",
        "Your burner rings once. A voice says: “This is {rival}. Enjoy it while it lasts.” Then the line goes dead.",
        "A pizza you didn’t order arrives with every slice cut into a skull. The receipt says “{rival}”.",
    ]

    static let intelTrue = [
        "The rumour mill grinds slow, but it grinds.",
        "Even a stopped clock, et cetera.",
        "Somebody on the street owes the hen party a thank-you card.",
        "Fact-checked by three blokes in a pub. All agreed.",
    ]

    static let intelFalse = [
        "Turns out it was a man in a pub doing an impression of a man in a pub.",
        "Sources have been demoted to ‘some lad’.",
        "The crates were full of decorative pebbles. Nobody is sure why.",
        "Our correspondent has been sacked, rehired and sacked again.",
    ]

    static let tipRight = [
        "{who} wants it known they’re ‘basically psychic now’.",
        "{who} is insufferable about it already.",
        "{who} has asked for a bonus. In cash. In a sock.",
        "{who} says the next one costs double. They’re joking. They’re not joking.",
    ]

    static let tipWrong = [
        "{who} blames Mercury being in retrograde, or possibly Rotherham.",
        "{who} says you must have heard it wrong. You didn’t.",
        "{who} has changed their number. Again.",
        "{who} insists it was right ‘spiritually’.",
    ]

    static func fill(_ text: String, city: String, good: String) -> String {
        text.replacingOccurrences(of: "{city}", with: city).replacingOccurrences(of: "{drug}", with: good)
    }
}
