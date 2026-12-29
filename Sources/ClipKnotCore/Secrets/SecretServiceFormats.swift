/// Further key formats, as a table: the fixed start, how many characters follow and which. All of
/// them need a random rest, because some starts are also words. Written down from what is known
/// about the services; where each entry was first described is not recorded.
///
/// Left out on purpose: keys a service publishes in its web pages (`pk_live_`, `phc_`,
/// `sb_publishable_`), as everyone may read them.
enum SecretServiceFormats {
    static let all: [SecretTokenFormat] = table.split(separator: "\n").compactMap { line in
        let fields = line.split(separator: " ")
        // A line that starts with a blank names the area.
        guard line.first != " ", fields.count >= 3 else { return nil }
        let bounds = fields[1].split(separator: "-").compactMap { Int($0) }
        guard let characters = sets[String(fields[2])], let low = bounds.first,
            let high = bounds.last
        else { return nil }
        return SecretTokenFormat(String(fields[0]), characters, low...high, random: true)
    }

    private static let sets: [String: ASCIISet] = [
        "hex": .hex, "alnum": .alphanumeric, "upper": .upperAlphanumeric, "word": .word,
        "url": .url, "dotted": .dotted, "base64": .base64, "base64url": .base64URL,
    ]

    private static let table = """
         AI models, agents and what runs them
        sk- 32-32 hex DeepSeek
        sk- 40-64 alnum OpenAI and services that follow it
        sk- 40-120 url OpenAI-compatible gateways
        sk-helicone- 20-80 url Helicone
        sk-litellm- 20-80 url LiteLLM
        sk-kimi- 32-80 alnum Kimi
        sess- 40-40 alnum OpenAI session
        csk- 40-64 alnum Cerebras
        fw_ 20-64 alnum Fireworks
        fpk_ 20-64 alnum Fireworks
        fc- 32-32 hex Firecrawl
        tgp_v1_ 40-48 url Together
        esecret_ 24-64 alnum Anyscale
        jina_ 40-80 alnum Jina
        pa- 40-48 url Voyage
        e2b_ 32-64 hex E2B
        bb_live_ 20-64 url Browserbase
        bb_test_ 20-64 url Browserbase
        bu_ 32-64 url Browser Use
        m0- 32-64 alnum Mem0
        llx- 40-64 alnum LlamaCloud
        rpa_ 40-60 alnum RunPod
        flp_ 30-64 alnum Friendli
        crsr_ 64-64 hex Cursor
        key_ 64-128 hex Cursor and Runway
        sk_ 48-48 hex ElevenLabs
        sk_car_ 16-40 alnum Cartesia
        pckey_ 50-90 word Pinecone
        cr- 40-64 hex CodeRabbit
        ctx7sk- 32-40 url Context7
        cog_ 40-64 alnum Devin
        apk_user_ 30-120 url Devin
        apk_ 40-120 url Devin
        vck_ 40-64 alnum Vercel AI Gateway
        wandb_v1_ 40-120 word Weights & Biases
        bt-st- 40-60 alnum Braintrust
        dtn_ 60-70 hex Daytona
        hl_sk_ 30-64 alnum Humanloop
        mxb_ 24-64 alnum Mixedbread
        nk- 32-64 url Nomic
        app- 24-24 alnum Dify
        dataset- 24-24 alnum Dify
        ak- 22-22 alnum Modal
        as- 22-22 alnum Modal
        ak_ 20-20 url Composio
        KGAT_ 32-32 hex Kaggle
        zpka_ 32-50 word Zuplo
        zpcli_ 32-70 word Zuplo
        AQ.Ab8 40-60 url Google AI
        nvapi- 40-80 url NVIDIA
        secret-token: 20-120 base64url tokens in the form of RFC 8959
         Cloud, hosting and infrastructure
        dose 32-34 hex Databricks OAuth
        dkea 32-34 hex Databricks
        cfut_ 40-64 alnum Cloudflare user token
        cfat_ 40-64 alnum Cloudflare account token
        cfk_ 40-64 alnum Cloudflare global key
        0x4AAAA 24-40 url Cloudflare Turnstile
        AKLT 40-64 alnum Volcengine
        SCW 17-17 upper Scaleway
        fm1r_ 80-1000 base64 Fly.io
        fm1a_ 80-1000 base64 Fly.io
        vcp_ 40-64 alnum Vercel
        vci_ 40-64 alnum Vercel
        vca_ 40-64 alnum Vercel
        vcr_ 40-64 alnum Vercel
        nfc_ 36-40 alnum Netlify
        nfo_ 36-40 alnum Netlify
        nfb_ 36-40 alnum Netlify
        nfu_ 36-40 alnum Netlify
        K00 28-28 base64 Backblaze B2
        oxide-token- 40-64 alnum Oxide
        ory_at_ 40-100 dotted Ory
        ory_rt_ 40-100 dotted Ory
        ory_st_ 24-40 alnum Ory
        ory_pat_ 24-40 alnum Ory
        aivenv1 100-200 base64 Aiven
        SUA 55-55 upper NATS seed of a user
        SAA 55-55 upper NATS seed of an account
        SOA 55-55 upper NATS seed of an operator
        AGE-PLUGIN- 40-400 upper age plug-in identity
        pk1_ 64-64 hex Porkbun
        sk1_ 64-64 hex Porkbun
        nbp_ 36-36 alnum NetBird
        dt0s01. 60-110 dotted Dynatrace
        dt0s02. 60-110 dotted Dynatrace
        dt0s08. 60-110 dotted Dynatrace
        dt0s16. 60-110 dotted Dynatrace
         Source code, CI and packages
        glffct- 20-60 url GitLab
        glwt- 20-60 url GitLab
        CCIPAT_ 40-90 word CircleCI
        CCIPRJ_ 40-90 word CircleCI
        bkct_ 40-40 hex Buildkite cluster token
        bkar_ 40-40 hex Buildkite agent registration
        bkaj_ 40-200 url Buildkite job token
        bkpt_ 40-40 hex Buildkite
        ATSTT3 100-250 base64url Atlassian
        ATOATT3 100-250 base64url Atlassian
        sqco_ 40-40 hex SonarQube
        snyk_uat. 40-120 dotted Snyk
        snyk_sat. 40-120 dotted Snyk
        chpt_ 24-40 alnum Chromatic
        depot_ 50-90 alnum Depot
        depot_org_ 40-90 alnum Depot
        depot_project_ 40-90 alnum Depot
        nsct_ 24-80 url Namespace
        tuist_ 36-90 base64url Tuist
        cio 32-32 alnum crates.io
        cmVmdGtu 56-72 alnum JFrog reference token
        jsrp_ 30-60 alnum JSR
        jsrs_ 30-60 alnum JSR
        dno_ 32-40 alnum Deno
        ddo_ 32-40 alnum Deno
        tr_pat_ 30-50 alnum Trigger.dev
        tr_stg_ 20-30 alnum Trigger.dev
        tr_preview_ 20-30 alnum Trigger.dev
        signkey-prod- 32-64 hex Inngest
        signkey-test- 32-64 hex Inngest
        sktsec_ 40-60 word Socket
        AIK_ 40-90 word Aikido
        spu- 32-32 hex Spectral
        spp- 32-32 hex Spectral
        NF- 32-32 alnum Nightfall
        rootly_ 40-80 hex Rootly
        isat_ 24-80 url Iterative Studio
        vtwn_ 24-60 alnum Val Town
        lip_ 20-24 alnum Lichess
        lio_ 20-40 alnum Lichess
        mrp_ 40-60 alnum Modrinth
        tgpat_ 40-60 alnum Tolgee
        tgpak_ 40-60 alnum Tolgee
         Secrets, identity and access
        A3- 34-44 dotted 1Password
        dp.scim. 40-64 alnum Doppler
        dp.audit. 40-64 alnum Doppler
        dp.said. 40-64 alnum Doppler
        dp.rp. 40-64 alnum Doppler
        st. 60-120 dotted Infisical
        permit_key_ 40-120 alnum Permit
        b.AAAAA 90-300 url Vault batch token
        s. 24-24 alnum Vault, before version 1.10
        ajkey_ 24-40 url Arcjet
        secret-live- 30-60 base64url Stytch
        secret-test- 30-60 base64url Stytch
        persona_production_ 36-36 url Persona
        persona_sandbox_ 36-36 url Persona
        jca_ 36-40 alnum JumpCloud
        ES_ 30-40 hex hCaptcha
        vat_ 30-80 alnum Vanta
        standard_ 100-300 hex Appwrite
         Payment and trade
        shpua_ 32-64 hex Shopify
        shprt_ 32-64 hex Shopify
        prtapi_ 32-64 hex Shopify partners
        atkn_ 32-120 alnum Shopify CLI
        rzp_test_ 14-20 alnum Razorpay
        A21AA 60-120 url PayPal
        access_token$production$ 40-60 url PayPal Braintree
        access_token$sandbox$ 40-60 url PayPal Braintree
        pdl_live_ 40-80 word Paddle
        pdl_sdbx_ 40-80 word Paddle
        polar_oat_ 30-60 alnum Polar
        polar_pat_ 30-60 alnum Polar
        polar_whs_ 30-60 alnum Polar
        $aact_ 80-200 dotted Asaas
        creem_ 18-40 alnum Creem
        skey_live_ 16-30 alnum Omise
        skey_test_ 16-30 alnum Omise
        skey_ 16-30 alnum Omise
        sk_sbox_ 24-40 alnum Checkout.com
        sk_ 36-36 url Checkout.com
        xnd_production_ 40-80 alnum Xendit
        xnd_development_ 40-80 alnum Xendit
        APP_USR- 40-90 url Mercado Pago
        Mid-server- 20-40 url Midtrans
        SB-Mid-server- 20-40 url Midtrans
        ck_ 40-40 hex WooCommerce
        cs_ 40-40 hex WooCommerce
        STAGE_ 64-64 hex WePay
        PRODUCTION_ 64-64 hex WePay
        bxt_ 30-60 alnum Brex
        amzn.mws. 36-36 url Amazon MWS
        amzn1.oa2-cs.v1. 64-64 hex Login with Amazon
        Atza| 80-2000 base64url Amazon
        Atzr| 80-2000 base64url Amazon
        seam_ 24-60 word Seam
        sq0iss- 22-64 url Square
        cal_live_ 32-32 hex Cal.com
         Messages and mail
        xoxe.xapp- 60-255 url Slack configuration
        xwfp- 20-255 url Slack workflow
        xoxd- 60-400 base64url Slack cookie
        xoxc- 40-255 url Slack client
        mfa. 60-100 url Discord
        SK 32-32 hex Twilio
        mlsn. 60-70 hex MailerSend
        md- 22-22 url Mandrill
        os_v2_app_ 80-130 alnum OneSignal
        os_v2_org_ 80-130 alnum OneSignal
        tk_ 29-29 alnum ntfy
        syt_ 30-120 word Matrix
        KEY0 50-60 word Telnyx
        testsk_ 30-60 base64 Svix
        dG9r 52-60 base64 Intercom
        pk_prod_ 24-40 upper Courier
        inc_ 40-80 alnum incident.io
        fhb- 32-64 alnum FireHydrant
        mdb_sa_sk_ 36-50 url MongoDB Atlas
        fsq3 40-50 base64 Foursquare
         Watching and measuring
        NRRA- 40-44 hex New Relic
        NRIQ- 32-32 url New Relic
        hcaik_ 50-70 alnum Honeycomb
        hcbik_ 50-70 alnum Honeycomb
        hcxik_ 50-70 alnum Honeycomb
        hcalk_ 50-70 alnum Honeycomb
        hcamk_ 50-70 alnum Honeycomb
        hcw_ 24-40 alnum Healthchecks
        phs_ 40-64 alnum PostHog
        phr_ 40-64 alnum PostHog
        pha_ 40-64 alnum PostHog
        spsk_ 40-64 alnum Speakeasy
        p.eyJ 60-300 dotted Tinybird
         Data
        AstraCS: 60-120 base64url Astra
        astraCS: 60-120 base64url Astra
        fnA 37-40 url Fauna
        xau_ 24-64 alnum Xata
        essu_ 60-120 base64 Elastic Cloud
        CCDB1_ 40-80 word CockroachDB
        cbkey_ 32-64 url Crunchy Bridge
        dbtu_ 40-64 url dbt
        dbtc_ 40-64 url dbt
        dbts_ 40-120 base64url dbt
        mzp_ 60-70 hex Materialize
        retool_ 24-40 alnum Retool
        CG- 24-24 alnum CoinGecko
        nc_pat_ 40-50 alnum NocoDB
        sm_atp_ 16-40 alnum Settlemint
        sm_pat_ 16-40 alnum Settlemint
        sm_sat_ 16-40 alnum Settlemint
         Work, documents and sites
        bpk- 32-32 hex Builder.io
        gb_api_ 36-60 alnum GitBook
        figu_ 30-64 url Figma
        figh_ 30-64 url Figma
        figo_ 30-64 url Figma
        figor_ 30-64 url Figma
        lin_wh_ 32-64 alnum Linear
        PMAT- 26-26 upper Postman
        tly- 32-60 alnum Tally
        plane_api_ 32-40 hex Plane
        n8n_api_ 32-64 alnum n8n
        cnvca 40-60 url Canva
        api_live. 40-60 dotted Close
        api_ 40-60 dotted Close
        pat-ap1- 36-36 url HubSpot
        na1-1 36-36 url HubSpot
        scp-live- 32-32 hex Scrapfly
        scp-test- 32-32 hex Scrapfly
        PT 48-48 hex SignalWire
        aio_ 28-28 alnum Adafruit
        BBUS- 30-40 alnum Ubidots
        BBFI- 30-42 alnum Ubidots
        samsara_api_ 30-40 alnum Samsara
        RGAPI- 36-36 url Riot Games
        prj_live_sk_ 40-40 hex Radar
        prj_test_sk_ 40-40 hex Radar
        private_ 24-40 base64 ImageKit
        apify_proxy_ 32-50 alnum Apify
        wrkaus- 60-100 alnum Workato
        s-s4t2af- 64-64 hex Intra 42
        s-s4t2ud- 64-64 hex Intra 42
        u-s4t2af- 64-64 hex Intra 42
        u-s4t2ud- 64-64 hex Intra 42
         Social networks
        EAA 81-400 alnum Meta
        IGQV 80-300 url Instagram
        IGAA 80-300 url Instagram
        TH 100-300 alnum Threads
        pina_ 40-100 alnum Pinterest
        WPL_AP1. 20-60 dotted LinkedIn
        act. 40-90 dotted TikTok
        oauth: 30-30 alnum Twitch chat
         Crypto currencies
        alcht_ 28-32 alnum Alchemy
        alch_ 28-40 alnum Alchemy
        xprv 107-108 alnum extended private key
        yprv 107-108 alnum extended private key
        zprv 107-108 alnum extended private key
        tprv 107-108 alnum extended private key
        nsec1 58-58 alnum Nostr
        suiprivkey1 58-60 alnum Sui
        edsk 50-94 alnum Tezos
        ed25519: 86-90 alnum NEAR
        mainnet 32-32 alnum Blockfrost
        preprod 32-32 alnum Blockfrost
        """
}
