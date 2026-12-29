/// Names of services that hand out keys. Next to `key` such a name makes a credential of it
/// (`mapbox_key`), and a random value right behind the bare name is one as well
/// (`postmark: <uuid>`).
enum SecretServiceNames {
    /// Written as one word, in lower case. Names that are also ordinary words (`box`, `front`,
    /// `line`) are in `ambiguous`, where only `key` next to them counts.
    static let distinct = NameWords.set(
        // Models and what runs them.
        "ai openai anthropic claude deepseek mistral cohere huggingface perplexity groq "
            + "cerebras fireworksai togetherai openrouter elevenlabs assemblyai deepgram "
            + "stability stabilityai runwayml runpod vastai baseten anyscale "
            + "langchain langsmith langfuse langgraph llamacloud llamaindex pinecone weaviate "
            + "qdrant milvus zilliz chromadb firecrawl tavily serpapi serper browserbase "
            + "browserless apify scrapfly scrapingbee scraperapi zenrows brightdata oxylabs "
            + "smartproxy diffbot wandb cometml neptuneai clearml clarifai imagga cloudsight "
            + "dashscope siliconflow zhipu baichuan minimax volcengine vertexai "
            + "voyageai jina nomic helicone portkey litellm vapi retell heygen synthesia tavus "
            + "wolframalpha wolfram "
            // Cloud and hosting.
            + "aws amazon azure gcp gcloud cloudflare digitalocean linode vultr hetzner scaleway "
            + "ovh upcloud exoscale equinix rackspace heroku netlify vercel flyio railway "
            + "koyeb gandi godaddy namecheap porkbun dnsimple dnsmadeeasy cloudns nsone "
            + "fastly bunnycdn bunnynet keycdn stackpath akamai backblaze wasabi alibaba aliyun "
            + "tencent huaweicloud yandex oracle ibm databricks snowflake "
            // Code, builds and packages.
            + "github gitlab bitbucket gitea codeberg circleci travisci buildkite jenkins teamcity "
            + "appveyor codefresh codemagic bitrise drone sonar sonarqube sonarcloud "
            + "codecov coveralls codacy codeclimate snyk semgrep veracode checkmarx whitesource "
            + "sentry rollbar bugsnag airbrake raygun honeybadger npm "
            + "pypi rubygems nuget dockerhub "
            + "jfrog artifactory cloudsmith packagecloud gemfury terraform pulumi ansible "
            + "launchdarkly configcat flagsmith optimizely growthbook cypress browserstack "
            + "saucelabs lambdatest postman readme gitbook swaggerhub sourcegraph "
            // Logs and measuring.
            + "datadog newrelic splunk sumologic loggly logzio logdna papertrail logentries "
            + "logtail betterstack honeycomb lightstep grafana dynatrace appdynamics instana "
            + "pagerduty opsgenie victorops statuspage uptimerobot pingdom statuscake checkly "
            + "cronitor healthchecks amplitude mixpanel posthog fullstory hotjar "
            + "logrocket pendo appcues userpilot rudderstack matomo "
            + "keenio keen geckoboard databox chartmogul baremetrics profitwell tinybird "
            // Messages and mail.
            + "slack telegram whatsapp mattermost rocketchat zulip webex pusher pubnub ably "
            + "sendbird onesignal airship urbanairship pushover pushbullet twilio vonage nexmo "
            + "plivo telnyx sinch messagebird clicksend textlocal textmagic infobip "
            + "signalwire sendgrid mailgun mailchimp mandrill postmark sparkpost mailjet "
            + "sendinblue brevo klaviyo customerio iterable braze convertkit activecampaign "
            + "getresponse mailerlite mailersend moosend omnisend pepipost netcore "
            + "elasticemail socketlabs mailtrap mailosaur mailboxlayer zerobounce neverbounce "
            + "kickbox debounce hunterio emailable intercom zendesk freshdesk helpscout "
            + "livechat tawk gorgias gladly kustomer agora livekit wechat dingtalk feishu "
            + "larksuite "
            // Payment and trade.
            + "stripe paypal braintree adyen squareup klarna mollie razorpay paystack flutterwave "
            + "midtrans xendit omise payu paytm phonepe cashfree instamojo mercadopago pagseguro "
            + "gocardless plaid dwolla wepay authorizenet worldpay cybersource checkoutcom "
            + "recurly chargebee chargify paddle lemonsqueezy gumroad fastspring shopify "
            + "woocommerce bigcommerce magento prestashop shippo easypost shipstation shipengine "
            + "aftership taxjar avalara printful printify etsy ebay moneywave asaas cielo iyzico "
            + "coinbase binance kraken kucoin bitfinex bitstamp bittrex poloniex bybit okx "
            + "huobi gemini coinmarketcap coingecko cryptocompare etherscan bscscan polygonscan "
            + "arbiscan infura alchemy moralis quicknode blockcypher blocknative tatum "
            + "finnhub alphavantage iexcloud twelvedata marketstack fixer currencylayer "
            + "openexchangerates exchangerate exchangeratesapi quandl xero quickbooks "
            // Maps, weather and data.
            + "mapbox maptiler tomtom hereapi mapquest geoapify opencage locationiq positionstack "
            + "ipstack ipinfo ipdata ipgeolocation maxmind openweathermap openweather "
            + "accuweather weatherstack weatherapi tomorrowio stormglass "
            + "aviationstack flightaware foursquare yelp tripadvisor numverify rapidapi apilayer "
            + "shodan virustotal censys securitytrails greynoise abuseipdb urlscan alienvault "
            + "hibp clearbit fullcontact peopledatalabs zoominfo crunchbase "
            // Documents, work and sites.
            + "notion airtable asana trello jira confluence atlassian clickup mondaycom basecamp "
            + "todoist evernote figma canva dropbox contentful sanityio prismic storyblok datocms "
            + "strapi wordpress webflow squarespace wix algolia typesense meilisearch "
            + "elasticsearch opensearch typeform jotform surveymonkey calendly docusign pandadoc "
            + "hellosign dropboxsign hubspot salesforce pipedrive zoho freshsales closecrm "
            + "insightly zapier ifttt workato pipedream cloudinary imgix imagekit uploadcare "
            + "filestack transloadit tinypng unsplash pexels pixabay giphy tenor lokalise crowdin "
            + "transifex deepl smartling hybiscus bannerbear screenshotlayer "
            // Networks, sign-in and secrets.
            + "facebook instagram twitter linkedin pinterest reddit tumblr snapchat tiktok twitch "
            + "youtube spotify soundcloud lastfm strava fitbit withings garmin riotgames "
            + "discord deviantart flickr disqus vimeo wistia mux dailymotion yahoo "
            + "auth0 okta onelogin workos stytch clerk kinde frontegg descope fusionauth keycloak "
            + "duo authy yubico jumpcloud doppler infisical hashicorp bitwarden "
            + "lastpass dashlane tailscale zerotier ngrok twingate wireguard cisco meraki "
            // Things and the rest.
            + "adafruit particleio blynk ubidots thingspeak losant samsara smartthings nestlabs "
            + "philipshue homeassistant wakatime nasa tmdb omdb igdb rawg edamam spoonacular "
            + "nutritionix supabase firebase fcm gcm planetscale neondb upstash "
            + "cockroachdb mongodb couchbase fauna faunadb xata hasura appwrite convex "
            + "builderio uploadthing liveblocks inngest triggerdev onfido "
            + "jumio veriff sumsub recaptcha hcaptcha turnstile")

    static let ambiguous = NameWords.set(
        "box line here segment square block close linear height bitly clay cursor customer "
            + "customers google microsoft apple meta stream daily loops render fly deno bun "
            + "e2b exa wit rev beam banana together fireworks replit scale surge sage nylas "
            + "hive guru harvest toggl clockify everhour monday coda tally cal zoom lob ghost "
            + "ship shipping maps weather geocoding translate captcha sms smtp mail email push "
            + "tracking hec license telemetry apm insights analytics crm erp billing payment "
            + "merchant gateway bot channel tenant partner vendor developer dev staging prod "
            + "heap drip phrase copper persona modal steam unleash "
            + "drift apollo tray bandwidth axiom "
            + "replicate retool plausible fathom chromatic percy gemini moonshot crisp quay vault "
            + "production live sandbox env environment server client backend site flagship")

    /// `customer.io`, `new relic`, `open ai`: names people write in two words.
    static let pairs = NameWords.set(
        "customerio newrelic openai sendgrid mailgun hubspot "
            + "pagerduty circleci travisci bigcommerce "
            + "quickbooks activecampaign messagebird launchdarkly datadog sumologic digitalocean "
            + "cloudflare elevenlabs assemblyai huggingface deepseek youtube "
            + "linkedin github gitlab "
            + "statuspage opsgenie openweather mailchimp builderio keenio sonarcloud sonarqube "
            + "snapchat dockerhub codeclimate closecrm hunterio logzio ai21 onesignal sendinblue "
            + "hellosign pandadoc webflow freshdesk helpscout launchdarkly paypal lemonsqueezy "
            + "tomorrowio thingspeak homeassistant")
}
