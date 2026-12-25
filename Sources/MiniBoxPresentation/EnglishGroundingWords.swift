import Foundation

/// The word lists of the English check. Everything here is lowercase and has no accents.
enum EnglishWords {
    private static func set(_ text: String) -> Set<String> { Set(text.split(whereSeparator: \.isWhitespace).map(String.init)) }

    /// Words that carry the grammar and not the subject. They prove nothing, so they never count for or against a sentence.
    static let grammar = set("""
    a an the this that these those there here it its itself he him his himself she her hers herself they them their theirs themselves we us our ours
    ourselves you your yours yourself i me my mine myself who whom whose which what when where why how one ones someone somebody anyone anybody everyone
    everybody nobody none something anything everything nothing each every either neither both all any some many much more most few fewer less least other
    others another such same own several enough and or but nor so yet if unless because since while whereas although though as than then of to in on at by for from
    with without within into onto over under above below between among through throughout during before after until till about against around across
    along behind beside besides beyond near off out up down upon via per toward towards despite except like unlike am is are was were be been being do
    does did doing done have has had having will would shall should can could may might must ought cannot not no yes never ever always often sometimes
    usually longer anymore already still just only also too even again once now soon later today tomorrow yesterday tonight almost nearly quite rather very really well however
    therefore thus instead otherwise meanwhile first second third last next please ok okay let lets got get gets getting
    dont doesnt didnt isnt arent wasnt werent hasnt havent hadnt wont wouldnt shouldnt couldnt cant mustnt neednt aint
    """)

    /// Grammar that a text in another language does not have. It says that a text is in English.
    static let marks = set("the of and to is in for that with this was are it be by not have from or an will we you has they on at were would can their")
    /// The same for the languages that share the alphabet. No word here is also common in English.
    static let foreignMarks = set("""
    de nao mas sao ja ate tem ser pode ele ela muito quando como entre ainda depois voce ter el la los las una del en con pero su le les des du et est une dans
    pour qui sur avec der und ist nicht ein eine mit von zu den il di che della sono
    """)

    static let negations = set("not no never none nobody nothing neither nor without cannot hardly barely")
    /// A sentence with one of these says when, how much or on what condition, so its opposite is not simply false.
    static let limits = set("only just all every always necessarily until till before unless enough more less than if whether when whenever once while except after most entirely completely fully exactly")
    /// With one of these a sentence speaks of what may be. "Will" is not here: "will not pay" denies "pays".
    static let modals = set("can could may might must shall should would ought")

    /// Capital letters that no name needs: days, months, languages, peoples, titles, and the words of offices and teams.
    static let capital = set("""
    monday tuesday wednesday thursday friday saturday sunday mon tue tues wed thu thur thurs fri sat sun january february march april may june july august
    september october november december jan feb mar apr jun jul aug sep sept oct nov dec christmas easter carnival thanksgiving halloween ramadan
    english portuguese spanish french german italian dutch chinese japanese korean arabic russian hindi hebrew turkish greek polish swedish danish norwegian
    finnish american british brazilian mexican canadian swiss belgian austrian hungarian czech romanian ukrainian israeli iranian egyptian nigerian kenyan vietnamese thai indonesian cuban venezuelan uruguayan paraguayan bolivian ecuadorian european african asian australian indian irish scottish argentine argentinian chilean colombian peruvian
    christian catholic protestant jewish muslim buddhist latin western eastern northern southern atlantic pacific arctic mediterranean internet
    mr mrs ms miss dr prof sir madam sr jr phd ceo cfo cto coo cio ciso vp hr pr qa it ai ia ii iii iv vi vii viii ix xi xii
    api apis url urls http https html css json xml yaml csv pdf pdfs sql sdk cli gui ide ui ux id ids pin usb wifi vpn dns ip ssl tls ssh faq faqs tv pc cpu gpu ram ssd
    usd eur gbp brl vat kpi kpis roi eta asap fyi tbd todo wip mvp poc diy gps sms utc gmt am pm bc ad llm llms ocr pr prs ci cd qr atm rsvp dna covid
    """)

    /// Common words that a writer sometimes gives a capital ("the Legal Department", "Phase 1") or that a translation brings.
    static let ordinary = set("""
    abbey able absolute academic access account accountant accounting accounts act action active actor actual add address administration admiral advance adviser advisory agency agenda agent
    agreement aid air aircraft airport alert algorithm allergy alley allocation allow allowance ambassador ambulance amount angel annex annual answer app appeal appendix applicant application
    appointment apprentice approach approval approve architect archive area arena army arrival arrow art article artist artistic ask assembly assessment asset assignment assistant association
    assume attachment attempt attendance attention attic attorney attribute auction audience audit aunt author authority autonomy autumn avatar avenue award bachelor back backend backup bad
    badge baggage baker bakery balance balcony ballot bandage bank banker banner bar barber barrier base basement basic basket bathroom battery bay beach bean bed bedroom beef beer behavior
    behaviour belief benchmark beneficiary benefit beta better bicycle bid big bigger bill billing billion birth birthday bishop black block blog blue board boarding boat body boiler bond bonus
    book boolean border borrower boss bot bottle bottom boulevard bowl box boxing bracket brain branch brand breach bread breakfast breeding brick bridge brief bring broadcast brochure broker
    bronze brother brown browser budget buffer bug build builder building bullet bus business busy butcher butter button buy buyer bylaw cable cache cadastre cafe calendar call campaign campus
    cancel candidate canvas cape capital captain car card cardiology care cargo carnival carousel carpenter carpentry carpet carrier carry case cash cashier castle catalog category cathedral
    cattle cause cave ceiling cell cellar cement cemetery census center central centre ceremony certain certificate chain chair chairman chamber champion championship chancellor change changelog
    channel chapel chapter character charity chart charter chat cheap check checkbox cheese chef chemical chicken chief child childhood choice choose chore church circle circus citizen city
    civic civil claim class classic clause clean cleaner cleanup clear clearance clerk client cliff climate clinic close cloth clothing cloud club cluster coach coal coalition coast code
    codebase coffee coin cold collection collective college colonel colony color column combat combined come comfort command commander comment commerce commercial commission commit committee
    commodity common commonwealth communist community companion company compare comparison competition complaint complete complex compliance complicated component compost compound compulsory
    computer concept concern concert conclusion concrete condition conduct conference confidence configuration confirm conflict congress consent conservative consider consortium constant
    constitution construction consulate consultant consumer consumption contact container content contest context continent continue contract contractor contribution contributor control convent
    converter cook cookie cool cooperative copy copyright core corporate corporation correct corridor cost council councillor councilor counsel count counter country county coupon courier course
    court courtyard cover coverage craft create creative creche credit creditor crew crime crisis crop crossing crown culture cup cupboard currency current curriculum curtain custom customer
    customs cut cycle daily dairy dam damage dancer dark dashboard data database dataset date daughter day daycare deadline deal dean debate debt debtor debug decide decimal decision declaration
    decree deep default defence defendant defense define degree delay delegate delegation delete deliver delivery demand demo democratic demolition density dentist department departure deposit
    depot deputy derivative derived descriptor desert design designer desk desktop destination detail detect detective determination developer device diagnosis diagram dialogue dictionary diet
    different difficult digest digital dinner diploma direct directive director directory disability disaster discipline disclaimer discount discovery disease dish dispute distance distributor
    district dividend division do doc dock doctor doctorate document documentation dollar domain donation door dormitory dosage double download draft drainage draw drawing dream dress drill
    driver drop dropdown drought drug dry due duke duration dust duty earlier early earth east easy eat ecology economic economy edge edit editor editorial effect effective eight elder elderly
    election electric electrician electron electronic elevator eleven email embargo embassy emergency emission empire employee employer employment empty end endpoint energy engine engineer
    enquiry enrollment enrolment ensure enter enterprise entertainment entrance entrepreneur entry envelope environment epidemic episode equal equality equipment equity era error escalator
    escape escort essay estate ethics euro evaluation evening event evidence exact exam example excavation excellence exchange executive exemption exhibit exhibition existing exit expand
    expansion expedition expenditure expense experimental expert explicit export exposure express extended extension extensive external extra extreme face facility factory faculty fail failure
    fair faith fall false family fan fare farewell farm farmer fashion fast father faucet feature federal federation fee feel fence ferry fertilizer festival fever fiction field figure file fill
    filter final finance financial find fine finger fire firewall fireworks first fiscal fish fishing fit fitness five fix fixed flag flat fleet flight flood floor flooring flow flower flyer
    focus folder follow font food foot footer foreign foreigner forest form formal formula fortune forum forward foster foundation foundry four frame fraud free freedom freelancer freight fresh
    friend front frontend frontier fruit fuel full function fund funeral furnace furniture further future gain gallery game garage garden gardener gas gate gateway gathering gender general
    generate generator generic genetics geography geology germ get gift girl give glass global glory glossary go goal gold good goods governance government governor grade graduate graduation
    grain grammar grant graph graphics grass gravity great green greenhouse grey grid grocery ground group grow growth guarantee guard guardian guest guide guideline guild gulf gym gymnasium
    habit habitat hairdresser half hall hallway hand handle hangar happen harbor harbour hard hardware harvest hazard head headcount header headline headquarters health healthcare hearing heart
    heat heater heating height helicopter help heritage hero high higher highway hill hiring historic history hold holder holiday home homepage homework honor honorary hook hope hospital host
    hostel hot hotel hotfix hour house household housekeeping housing huge human humanitarian humanities hundred hunting hygiene ice idea identifier identity ignore illegal illness image
    immigration immunity impact imperial implementation import important inbox inclusion income incomplete incorporated independence independent index indigenous individual industrial industry
    inequality infection inflation info information infrastructure ingredient inheritance initial initiative injury inn innovation input inquest inquiry inside insight inspector install
    installation installment institute insulation insurance insurer intake integer integration intelligence intention interest interface intern internal international interrupt interview
    interviewee introduction invalid invasion inventor inventory investment investor invoice irrigation island issue items itinerary jewelry job joint journal journalist joy judge judicial juice
    jungle junior justice juvenile keep kernel key keynote keyword kid kidney kindergarten king kingdom kiosk kitchen knight know knowledge lab label labor laboratory labour lady lake lamp land
    landlord lane language large larger last late later launch laundry law lawsuit lawyer layer layout lead leader leaf league learn lease leave lecture ledger left legacy legal legend
    legislation legislative lender length lesson letter level levy liability liberal liberty library license licensee licensor life lifestyle lifetime light lighting limit line link liquid list
    literacy literal literary literature litigation live liver livestock loan lobby local location lock log login logistics logo long lookup lose loss lot lottery love low lower luggage lunch
    luxury machine magistrate maid mail mailbox main maintenance major make makeup mall manager manifesto manual manufacturing manuscript map marathon margin marine maritime marker market
    marketing marriage mask master match material maternity math mathematics matrix matter maximum mayor meadow meal mean measure measurement meat mechanic media medical medicine meet member
    membership memo memory men menu merchant merge merger merit message metal method metro mid middle midwife migration military milk mill million mind mine mineral minimal minimum mining
    minister ministry minor minute mirror missile mission mixture mobile mobility mode model modern modernization modification modified module monastery money month monthly monument more morning
    mortgage mosque mother motor motorcycle motorway mountain mouth move movie multiple municipal municipality museum music name narrative nation national nationality native natural nature
    navbar navigation navy need negative negotiation neighborhood neighbour neighbourhood net network neutral new news newsletter night nine node noise nomination normal north notary note
    notebook notice nuclear number nurse nursery nursing nutrition oath object obligation observation observatory occupation ocean off offence offense offer office officer offspring oil old
    ombudsman onboarding oncology online only open operation operator opinion opponent opportunity opposition optics option optional orange orchard orchestra order ordinance organic organization
    origin original orphanage outbox outline outlook output outside overall overtime owner ownership oxygen pack package page paint painter pair palace panel panic paper parade paragraph
    parameter parcel pardon parent parental parish park parking parliament parser part partial participant participation partner partnership party pass passage passenger passport password past
    pastor patch patent path patience patient patrol pattern pay payload payment payroll peace pedestrian pediatrics penalty penitentiary pension people pepper perception perform performance
    period permission permit person personal pesticide petition petroleum pharmacy phase philosophy phone photo photographer phrase physical physician physics piano pick picture piece pier pill
    pillar pilot pink pipeline pizza place plain plaintiff plan planet planner plant plaster plastic plate platform play player playground plaza pledge plenty plot plugin plumber plumbing plus
    poem poet poetry point poison pole police policy poll pollution polytechnic pool pope pork port portal portrait position positive possession possible post poster potential pottery poultry
    pound poverty powder power practice prayer preference pregnancy premier premises premium preparation preschool prescription presence present presentation preservation presidency president
    presidential press prevention previous price pricing pride priest primary prime prince princess principal print printing priority prison privacy private pro problem procedure process
    procurement producer product production professional professor profile profit program programme progress project promise promotion proof proper property proposal prosecution prosecutor
    prosperity protection protest protocol proverb provider province provincial provision proxy psychologist psychology public publicity publisher publishing pull punishment pupil purchase
    purchasing purple purpose push put puzzle qualification quality quantity quarry quarter quay queen query question queue quick quiet quota quote racing racism radiation radio radiology rail
    railway rain rainfall raise ranch range rare rate rating raw reaction read reader readership ready real realty reason rebate rebellion recall receipt receive recent reception recession
    recipe recipient reconciliation reconstruction record recovery recreation recruiter recruitment rector recycling red redesign reduction refactor referee reference referendum refinery
    reflection reform refrigerator refugee refund refusal region regional register registrar registration registry regular regulation regulator rehearsal related relation relationship relative
    release reliability relief religion remember reminder remote removal remove renaissance renewal renovation rent rental repair replacement reply report reporter repository representative
    republic republican reputation request required requirement rescue research reseller reserve reservoir reset residence resident residential residue resignation resistance resolution resolve
    resort resource respect response responsibility rest restaurant restoration restore restriction result resume retail retailer retirement retreat retry return reunion revenue review revision
    revolution reward rhythm rice rich ride rifle rig right ring risk ritual rival river road roadmap robbery robot role rollback roof room root rotation rough round route router routine royal
    rug rule ruling rumor run runtime runway rural sacred sacrifice safe safety sail salary sale salt same sample sanction sanctuary sandbox sanitation satellite satisfaction save say scan
    scandal scenario scene schedule schema scheme scholar scholarship school science scientific scientist scissors scooter scope score scout screen script sculpture sea seafood seal search
    season seat secondary secret secretariat secretary section sector secure security see seed select selection self sell seller semester seminar senate senator send senior sense sentence
    sergeant series server service session set settings settlement setup seven severance severe sewage sewer shadow shape share shareholder shareholding sheet shelf shelter sheriff shift ship
    shipment shipping shipyard shoe shooting shop shore short show shower shrine side sidebar sign signal signature silence silicon silk silo silver similar simple singer single sink sister site
    situation six size sketch skill skin skip skirt sky sleep sleeve slide slow small smaller smart smelter snack snow soccer social socialist society socket sofa software soil solar soldier
    solidarity solution solve son song sort soul sound soup source south sovereignty space spam spare speak special specialist species specific specification spectrum speech speed spend spending
    spirit spokesperson sponsor sponsorship spouse spreadsheet spring sprint square stability stable stadium staff stage stairs stairway stake stall stamp stand standard standing star start
    startup state statement static station statistics status statute stay steam steel step stimulus stock stomach stone stop storage store storm story strain strait stranger strategic strategy
    straw stream street strength stress strike strip strong structure struggle student studio study style subcontractor subject submit subsequent subsidiary subsidy substation substitute subway
    success sudden suffix sugar suit suitcase suite summary summer summit sun sunrise sunset super superintendent supermarket supervisor supplement supplier supply support supporter supreme
    surcharge sure surface surgeon surgery surplus survey suspension sustainability sustainable swap sweat sweet swimming switch syllabus symbol sympathy symptom synagogue sync synthesis system
    table tablet tactic tag tailor take tale talent talk tank tape target tariff task tax taxi tea teacher team tech technical technician technology telecommunications telegraph telemetry
    telephone tell teller temperature template temple temporary ten tenancy tenant tendency tender tension tent term terminal terms terrace territory test text textbook textile theater theatre
    theft theme theory therapist thermal thesis thing think thousand thread three throne ticket tide tier tile timber time timeout timetable tiny tip title tobacco toilet token toll tone tool
    tooltip tooth top topic total tour tourism tournament tower town toxic toy trace track tracking trade trademark trading tradition traditional traffic tragedy trail train trainee trainer
    training tram transfer transit transition translation translator transmission transparency transparent transport trash travel treasurer treasury treatment treaty tree trend trial tribe
    tribunal tribute trigger trip triumph troop truck true trust trustee truth try tuition tune tunnel tuple turbine turn tutor twelve twenty twin two type typical umbrella uncle undergraduate
    underground understand understanding unemployment uniform union unique unit united universal universe university unknown unnecessary unrest update upgrade upper urban urgent usage use user
    usual utility vacancy vacation vaccination vaccine vacuum valid validation validity valley value van variety various vegetable vehicle vendor venture venue verdict verification version
    vessel veteran veterinary vice victim victory video view viewer villa village vineyard violence virtual virtue virus visa vision visit visitor visual vocabulary vocation vocational voice
    voltage volume volunteer vote voter voucher voyage wage wait waiter waitress waiver walk wall wallet want war ward wardrobe warehouse warning warrant warranty warrior washing waste watch
    watchdog water way weak wealth weapon wear weather web webhook website wedding week weekend weekly weight welcome welfare wellness west wheat wheel whisper white whitespace wholesale
    wholesaler wide widget width wife wild wilderness wildlife win wind window wine wing winter wiring wisdom withdrawal witness woman women wood word work worker workflow workforce workplace
    workshop world worse worship worst wound wrap write writer wrong yard year yellow yield young youth zone zoo
    """)

    /// Endings of common English words. A capital on one of them comes from a title or a translation, not from a name.
    static let ordinaryEndings = ["ing", "tion", "sion", "ment", "ness", "ship", "able", "ible", "ance", "ence", "ity", "ism", "ware", "work", "board", "ous", "ful", "less", "ical", "ional", "ology", "graphy", "hood", "ward", "ly"]

    /// First names, companies, products and cities that are never a common word. Only these are names for sure when the
    /// capital says nothing: at the start of a sentence and in a title. "Will", "Mark", "Grace" or "Apple" can start a true sentence, so they are out.
    static let people = set("""
    aaron adam adriana adriano adrian agnes aisha alan albert alberto alejandra alejandro alessandra alex alexander alexandra alexandre alexis alfred alice alicia aline alison allison amanda amelia ana anderson andre andrea andreas
    andrei andres andrew andy angela anita anna anne annie anthony antonia antonio ariana arjun arthur arturo ashley augusto barbara beatrice beatriz ben benjamin bernard bernardo beth betty bianca brad brandon brenda brian bruna
    bruno bryan caio camila camille carla carlos carmen carolina caroline carolyn catarina catherine cecilia cesar charles charlie charlotte chloe chris christina christine christopher clara clarissa claudia claudio colin connor
    craig cristiano cristina cynthia daniel daniela danielle danilo david davi debora deborah denise dennis derek diana diane diego dmitri dominic donald donna doris dorothy douglas duncan dylan eddie eduarda eduardo edward elaine
    elena eliana elias elisa elizabeth ellen emily emma enrique eric erica erik erika ernesto esteban esther ethan eugene eva evelyn fabiana fabio fabricio fatima felicia felipe felix fernanda fernando filipe fiona flavia flavio
    francesca francesco francisca francisco frederico gabriel gabriela gareth gary geoffrey george gerald gerard giovanna giovanni gisele giulia gonzalo gregory guilherme gustavo hannah harold harry hassan heather hector heitor
    helen helena helene henrique henry howard hugo ian igor ines ingrid irene isaac isabel isabela isabella ivan jack jacob jacqueline james jamie jane janet janice jason javier jean jeff jeffrey jennifer jenny jeremy jerry jessica
    jessie jim joan joana joao joaquim john johnny jonathan jordi jorge jose joseph joshua juan judith julia julian juliana juliano julie julio justin karen karina karl kate katherine kathleen kathryn katie keith kelly ken kenji kenneth
    kevin kimberly klaus kyle larissa larry laura lauren leandro leila leo leonardo leticia liam lidia lilian linda lisa livia lorena lorenzo louis louise luana lucas lucia luciana luciano lucy luigi luis luisa luiz luiza lukas luke
    maddie maddison madison maite manuel manuela marcela marcelo marcia marcio marco marcos marcus margaret maria mariana marie marina mario marisa marta martha martin martina mary mateo mateus matheus matilda matt matthew mauricio
    mauro maya megan mehmet melanie melissa michael michel michele michelle miguel mike mohamed mohammed monica muhammad murilo nadia nancy natalia natalie natasha nathan neil nicholas nicolas nicole nikhil nina noah nora norma olga
    oliver olivia omar oscar pablo pamela patricia patrick paul paula paulo pedro peter philip phillip pierre priscila priscilla priya rachel rafael rafaela raj rajesh ralph ramon raquel raul rebeca rebecca regina renan renata renato
    ricardo richard rita robert roberta roberto rodrigo roger rogerio ronald rosana ruth ryan sabrina samantha samuel sandra santiago sara sarah scott sean sebastian sergio seth sharon sheila shirley silvia simon simone sofia sonia sophia
    sophie stefan stephanie stephen steve steven stuart sunil susan suzana sylvia tania tatiana ted teresa terry thais theo theresa thiago thomas tiago tim timothy tina todd tom tomas tony tyler ursula valentina valeria vanessa
    vera veronica vicente vinicius vincent virginia vitor vitoria vivian vladimir walter wanda wei wendy wesley william willian xavier yara yasmin yolanda yuki yusuf zachary zoe
    """)
    static let brands = set("""
    adidas adobe airbnb airbus alibaba android anthropic asana atlassian aws azure bing bitbucket bloomberg bmw boeing bosch bradesco canva cassandra chatgpt chevrolet cisco claude calendly cloudflare codex cohere copilot datadog deepseek dell
    deloitte dhl disney django docusign doordash dropbox dynamodb ebay elasticsearch embraer ericsson etsy expedia facebook fastapi fedex figma firebase firefox gemini github gitlab gmail godaddy google grafana grammarly groq hashicorp heroku
    hetzner honda hostinger huawei hubspot hyundai ibm ikea instagram intuit ios ipad iphone itau jenkins jira jquery kafka kotlin kpmg kubernetes langchain laravel lenovo linkedin linux llama lyft macbook macos mailchimp mastercard mckinsey
    microsoft miro mistral mixpanel mongodb mysql natura netflix netlify netsuite nextjs nginx nike nintendo nissan nokia nubank nvidia okta ollama openai pagseguro paypal pepsi petrobras philips picpay pinecone
    pinterest playstation postgres postgresql powerpoint pytorch python qualcomm quickbooks rabbitmq reddit redis redshift renault salesforce samsung sendgrid shopify siemens skype snapchat snowflake sony spotify sqlite
    starbucks stripe supabase swiftui tableau tensorflow terraform tesla tiktok toyota trello twilio twitter typeform typescript uber unilever vercel verizon vimeo vodafone volkswagen volvo walmart webflow wechat whatsapp wikipedia
    woocommerce wordpress xerox xiaomi yahoo youtube zapier zara zendesk zillow
    """)
    static let places = set("""
    amsterdam angola argentina athens atlanta australia austria bangalore bangkok barcelona beijing belgium berlin bogota bolivia boston brasilia brazil brussels bucharest budapest cairo california canada chicago chile china colombia
    copenhagen croatia cuba curitiba dallas delhi denmark denver detroit dubai dublin ecuador edinburgh egypt ethiopia finland florida florianopolis fortaleza france frankfurt geneva germany ghana glasgow greece hamburg havana helsinki
    houston hungary iceland india indonesia iran iraq ireland israel istanbul italy jakarta japan johannesburg kenya lima lisbon london luxembourg lyon madrid malaysia manchester manila melbourne mexico miami milan minneapolis montevideo
    montreal morocco moscow mozambique mumbai munich nairobi netherlands nigeria norway osaka oslo ottawa pakistan paraguay paris peru philadelphia philippines poland porto portugal prague recife rome rotterdam russia salvador seattle
    seoul serbia shanghai singapore spain stockholm sweden switzerland sydney taiwan texas thailand tokyo toronto turin tunisia ukraine uruguay valencia vancouver venezuela venice vienna vietnam warsaw washington york zurich
    """)
    static let names = people.union(brands).union(places)

    /// The same place in the languages of the texts, and products with two names.
    static let otherNames: [String: [String]] = [
        "postgresql": ["postgres"], "postgres": ["postgresql"], "chatgpt": ["gpt"], "macos": ["mac"],
        "athens": ["atenas"], "austria": ["osterreich"], "belgium": ["belgica"], "berlin": ["berlim"], "brazil": ["brasil"], "brussels": ["bruxelas", "bruselas"], "cairo": ["cairo"],
        "copenhagen": ["copenhague"], "croatia": ["croacia"], "denmark": ["dinamarca", "danish"], "dubai": ["dubai"], "edinburgh": ["edimburgo"], "egypt": ["egito", "egipto"], "england": ["inglaterra"], "europe": ["europa"],
        "asia": ["asia"], "africa": ["africa"], "finland": ["finlandia", "finnish"], "florence": ["florenca", "florencia", "firenze"], "france": ["franca", "francia", "french"], "geneva": ["genebra", "ginebra"],
        "germany": ["alemanha", "alemania", "deutschland"], "greece": ["grecia", "greek"], "hamburg": ["hamburgo"], "hungary": ["hungria"], "iceland": ["islandia"], "ireland": ["irlanda", "irish"], "istanbul": ["istambul", "estambul"],
        "italy": ["italia"], "japan": ["japao", "japon"], "jerusalem": ["jerusalem"], "korea": ["coreia", "corea"], "lisbon": ["lisboa"], "london": ["londres"], "luxembourg": ["luxemburgo"], "marseille": ["marselha", "marsella"],
        "milan": ["milao", "milano"], "morocco": ["marrocos", "marruecos"], "moscow": ["moscou", "moscovo", "moscu"], "mozambique": ["mocambique"], "munich": ["munique"], "netherlands": ["dutch", "holland", "holanda", "baixos", "bajos"], "holland": ["holanda"],
        "norway": ["noruega", "norwegian"], "poland": ["polonia", "polish"], "prague": ["praga"], "rome": ["roma"], "romania": ["romenia", "rumania"], "russia": ["russia", "rusia"], "scotland": ["escocia"], "spain": ["espanha", "espana", "spanish"], "stockholm": ["estocolmo"],
        "sweden": ["suecia", "swedish"], "switzerland": ["suica", "suiza", "swiss"], "syria": ["siria"], "tokyo": ["toquio", "tokio"], "tunisia": ["tunisia", "tunez"], "turkey": ["turquia", "turkish"], "turin": ["turim"], "ukraine": ["ucrania"], "usa": ["eua", "us", "states", "unidos", "eeuu"],
        "venice": ["veneza", "venecia"], "vienna": ["viena"], "vietnam": ["vietna"], "wales": ["gales"], "warsaw": ["varsovia"], "york": ["iorque", "nyc", "ny"], "nyc": ["york", "iorque"], "zealand": ["zelandia"], "zurich": ["zurique"], "cologne": ["colonia"],
        "seville": ["sevilha", "sevilla"], "beijing": ["pequim", "pekin"], "singapore": ["cingapura", "singapur"], "philippines": ["filipinas"], "algeria": ["argelia"], "cyprus": ["chipre"], "lebanon": ["libano"], "jordan": ["jordania"],
    ]

    /// The first form of the verbs and nouns whose other forms do not follow the rule.
    static let irregular: [String: String] = [
        "sent": "send", "paid": "pay", "went": "go", "gone": "go", "left": "leave", "bought": "buy", "made": "make", "kept": "keep", "held": "hold", "told": "tell", "said": "say", "found": "find",
        "lost": "lose", "spent": "spend", "built": "build", "broke": "break", "broken": "break", "chose": "choose", "chosen": "choose", "wrote": "write", "written": "write", "grew": "grow", "grown": "grow",
        "fell": "fall", "fallen": "fall", "rose": "rise", "risen": "rise", "ran": "run", "began": "begin", "begun": "begin", "took": "take", "taken": "take", "gave": "give", "given": "give", "knew": "know",
        "known": "know", "saw": "see", "seen": "see", "met": "meet", "led": "lead", "sold": "sell", "thought": "think", "brought": "bring", "taught": "teach", "came": "come", "won": "win", "spoke": "speak",
        "spoken": "speak", "stood": "stand", "understood": "understand", "drew": "draw", "drawn": "draw", "drove": "drive", "driven": "drive", "ate": "eat", "eaten": "eat", "felt": "feel", "meant": "mean", "heard": "hear",
        "people": "person", "men": "man", "women": "woman", "children": "child", "worse": "bad", "worst": "bad", "better": "good", "best": "good", "died": "die", "dying": "die", "lying": "lie", "used": "use",
    ]

    /// "refuses", "refused" and "refusing" are one word. The result is only a key, never a text to show.
    static func root(_ word: String) -> String {
        var word = irregular[word] ?? word
        func cut(_ ending: String, _ other: String = "", from count: Int) -> Bool {
            guard word.count >= count, word.hasSuffix(ending) else { return false }
            word = word.dropLast(ending.count) + other
            return true
        }
        if !cut("ies", "y", from: 5), !word.hasSuffix("ss"), !word.hasSuffix("us"), !word.hasSuffix("is") { _ = cut("s", from: 4) }
        word = irregular[word] ?? word
        if !cut("ied", "y", from: 5), !cut("ing", from: 6), !word.hasSuffix("eed") { _ = cut("ed", from: 5) }
        if word.count >= 4 { _ = cut("e", from: 4) }
        if word.count >= 4, let last = word.last, word.dropLast().last == last { word.removeLast() }
        return word
    }

    static let ordinaryRoots = Set(ordinary.map(root))
    static func isOrdinary(_ word: String) -> Bool {
        capital.contains(word) || grammar.contains(word) || ordinaryRoots.contains(root(word)) || ordinaryEndings.contains { word.count >= $0.count + 3 && (word.hasSuffix($0) || word.hasSuffix($0 + "s")) }
    }
}
