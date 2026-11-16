-- GO dUDe Sri Lanka Production Reference Catalog Seed (idempotent)

INSERT INTO locations_catalog (id, name, area, city, address, lat, lng) VALUES
  ('loc-kollupitiya', 'Kollupitiya Junction', 'Colombo 03', 'Colombo', '42 Galle Road, Kollupitiya, Colombo 03', 6.9147, 79.8501),
  ('loc-wtc', 'World Trade Center', 'Colombo 01 (Fort)', 'Colombo', 'Echelon Square, Colombo 01', 6.9328, 79.8438),
  ('loc-bambalapitiya', 'Bambalapitiya Junction', 'Colombo 04', 'Colombo', '218 Marine Drive, Bambalapitiya, Colombo 04', 6.8935, 79.8552),
  ('loc-galleface', 'Galle Face Green Promenade', 'Colombo 01', 'Colombo', 'Galle Face Center Rd, Colombo 01', 6.9238, 79.8449),
  ('loc-cinnamon', 'Independence Square · Cinnamon Gardens', 'Colombo 07', 'Colombo', '7 Independence Ave, Colombo 07', 6.9044, 79.8686),
  ('loc-mtlavinia', 'Mount Lavinia Beach Road', 'Dehiwala-Mount Lavinia', 'Colombo', '104 Hotel Road, Mount Lavinia', 6.8329, 79.8631),
  ('loc-kandy', 'Kandy City Centre (KCC)', 'Dalada Veediya', 'Kandy', '5 Dalada Veediya, Kandy 20000', 7.2931, 80.6371),
  ('loc-galle', 'Galle Dutch Fort Lighthouse', 'Church Street', 'Galle', '18 Church St, Galle Fort 80000', 6.0248, 80.2194),
  ('loc-negombo', 'Negombo Lagoon Promenade', 'Lewis Place', 'Negombo', '88 Lewis Place, Negombo', 7.2314, 79.8412)
ON CONFLICT (id) DO NOTHING;

INSERT INTO vehicle_types (id, name, sinhala_tamil_sub, description, capacity, base_fare_lkr, per_km_rate_lkr, per_min_wait_lkr, parcel_handling_fee_lkr, eta_mins) VALUES
  ('bike', 'Scooter / Bike', 'මෝටර් බයිසිකල් · ஸ்கூட்டர்', 'Beat Colombo traffic fast · Solo rider or urgent parcels', '1 Passenger · Max 8kg Parcel', 110, 65, 8, 80, 3),
  ('tuktuk', 'Three-Wheeler (Tuk-Tuk)', 'ත්‍රීවීලර් · ஆட்டோ', 'Sri Lanka’s favourite open-breeze city ride & market courier', '3 Passengers · Max 25kg Load', 160, 95, 12, 80, 4),
  ('car', 'Car (AC Sedan)', 'මෝටර් රථය · சொகுசு கார்', 'Air-conditioned comfort for family & business travel', '4 Passengers · Full Boot Space', 320, 165, 18, 120, 6)
ON CONFLICT (id) DO NOTHING;

INSERT INTO restaurants (id, name, tagline, city, address, lat, lng, rating, review_count, delivery_time_mins, delivery_fee_lkr, distance_km, is_open, featured_promo, cuisine_tags, banner_color, illustration_type) VALUES
  ('rest-pilawoos', 'Hotel de Pilawoos', 'Colombo’s Iconic Griddle Kottu & Iced Milo Hub', 'Colombo', '417 Galle Road, Bambalapitiya, Colombo 04', 6.8950, 79.8550, 4.9, 2840, 22, 140, 1.8, TRUE, 'Free Iced Milo on Orders > LKR 2,500', '["Chicken Kottu", "Cheese Kottu", "Sri Lankan", "Late Night"]'::jsonb, '#15803d', 'cheese_kottu'),
  ('rest-upalis', 'Upali’s by Nawaloka', 'Heritage Village Rice & Curry, Hoppers & Kottu', 'Colombo', '65 C.W.W. Kannangara Mawatha, Colombo 07', 6.9125, 79.8620, 4.8, 1920, 28, 180, 2.3, TRUE, '20% Off Traditional Dinner Packs', '["Sri Lankan", "Lamprais", "Chicken Kottu", "Hoppers"]'::jsonb, '#166534', 'lamprais'),
  ('rest-ministry', 'Spice & Lagoon Crab Kitchen', 'Coastal Seafood Fried Rice, Prawn Wade & Jaffna Curry', 'Colombo', 'Old Dutch Hospital Precinct, Colombo 01', 6.9336, 79.8434, 4.9, 1340, 32, 220, 2.6, TRUE, '15% Off Lagoon Seafood Specials', '["Seafood", "Fried Rice", "Isso Wade", "Biriyani"]'::jsonb, '#0f766e', 'isso_wade'),
  ('rest-dinemore', 'Dinemore Kollupitiya', 'Loaded Submarines, Sawan Biriyani & Creamy Cheese Kottu', 'Colombo', '60A Dharmapala Mawatha, Colombo 03', 6.9110, 79.8520, 4.7, 3110, 20, 130, 1.2, TRUE, 'Buy 2 Submarines Save LKR 400', '["Biriyani", "Chicken Kottu", "Cheese Kottu", "Submarines"]'::jsonb, '#b45309', 'biriyani'),
  ('rest-rajabojun', 'Raja Bojun Ceylonese Kitchen', 'Royal Sri Lankan Feast, Kottu, Hoppers & Wattalappan', 'Colombo', 'Liberty Arcade, 282 R. A. De Mel Mawatha, Colombo 03', 6.9119, 79.8511, 4.6, 980, 25, 160, 1.5, TRUE, 'Free Dessert with Family Biriyani', '["Chicken Kottu", "Fried Rice", "Hoppers", "Sri Lankan"]'::jsonb, '#047857', 'kottu'),
  ('rest-streetburger', 'Street Burger Marine Drive', 'Charcoal-Grilled Gourmet Smash Burgers & Crispy Loaded Fries', 'Colombo', '35 Marine Drive, Bambalapitiya, Colombo 04', 6.8940, 79.8535, 4.8, 2290, 24, 150, 1.9, TRUE, 'LKR 350 Off Double Smash Combos', '["Burgers", "Cheese Kottu", "Fast Food", "Wraps"]'::jsonb, '#ca8a04', 'burger'),
  ('rest-mangotree', 'The Royal Biriyani & Tandoor', 'Dhum-Cooked Hyderabadi & Thalappakatti Mutton & Chicken Biriyani', 'Kandy', '82 Peradeniya Road, Kandy', 7.2852, 80.6285, 4.7, 870, 27, 150, 2.1, TRUE, 'Flat 25% Off Sawan Biriyani', '["Biriyani", "Fried Rice", "Chicken Kottu", "Indian"]'::jsonb, '#c2410c', 'biriyani'),
  ('rest-perera', 'Perera & Sons Heritage Bakers', 'Sri Lanka’s Favourite Short Eats, Lamprais & Devilled Fried Rice', 'Galle', '14 Wakwella Road, Galle', 6.0385, 80.2145, 4.5, 1640, 18, 110, 1.1, TRUE, 'Evening Short-Eats Box LKR 990', '["Lamprais", "Fried Rice", "Chicken Kottu", "Short Eats"]'::jsonb, '#1d4ed8', 'fried_rice')
ON CONFLICT (id) DO NOTHING;

INSERT INTO food_items (id, restaurant_id, name, category, description, price_lkr, large_price_delta_lkr, is_popular, is_spicy, prep_time_mins, calories, illustration_type) VALUES
  ('food-pil-1', 'rest-pilawoos', 'Special Roast Chicken Kottu', 'Kottu & Roti', 'Flaky godamba roti chopped on an iron griddle with spicy roast chicken, leeks, carrots, egg, and rich Colombo curry gravy.', 1250, 420, TRUE, TRUE, 15, 840, 'kottu'),
  ('food-pil-2', 'rest-pilawoos', 'Bambalapitiya Creamy Cheese Chicken Kottu', 'Kottu & Roti', 'Our famous rich milk-and-cheddar infused cheese kottu tossed with shredded pepper chicken and green chillies.', 1580, 480, TRUE, FALSE, 16, 980, 'cheese_kottu'),
  ('food-pil-3', 'rest-pilawoos', 'Colombo Street Iced Milo & Faluda Duo', 'Beverages & Desserts', 'Thick malted double-chocolate Iced Milo served alongside rose-syrup basil seed royal faluda.', 680, 200, TRUE, FALSE, 6, 460, 'faluda'),
  ('food-upa-1', 'rest-upalis', 'Village Style Pepper Chicken Kottu', 'Kottu & Roti', 'Prepared with stone-ground black pepper chicken curry, pandan leaves, roasted curry powder, and fresh godamba roti.', 1390, 450, TRUE, TRUE, 18, 810, 'kottu'),
  ('food-upa-2', 'rest-upalis', 'Dutch Burgher Baked Lamprais', 'Sri Lankan Classics', 'Ghee-infused samba rice slow-baked in banana leaf with mixed meat curry, frikkadels, blachan, ash plantain, and brinjal moju.', 1750, 500, TRUE, FALSE, 22, 920, 'lamprais'),
  ('food-upa-3', 'rest-upalis', 'Egg Hoppers & Chicken Curry Platter (5 Pcs)', 'Sri Lankan Classics', '2 bullseye egg hoppers + 3 crisp plain hoppers with fiery seeni sambol, lunu miris, and coconut gravy.', 1120, 350, FALSE, FALSE, 16, 670, 'hoppers'),
  ('food-min-1', 'rest-ministry', 'Negombo Devilled Seafood & Chicken Fried Rice', 'Biriyani & Rice', 'Wok-tossed basmati rice with lagoon prawns, cuttlefish, roast chicken, spring onions, chilli paste, and chop suey.', 1680, 520, TRUE, TRUE, 20, 890, 'fried_rice'),
  ('food-min-2', 'rest-ministry', 'Galle Face Crispy Prawn Isso Wade Platter (6 Pcs)', 'Sri Lankan Classics', 'Golden spiced lentil cakes topped with whole tiger prawns, fried curry leaves, red onions, and fiery green chilli sauce.', 980, 380, TRUE, TRUE, 12, 540, 'isso_wade'),
  ('food-min-3', 'rest-ministry', 'Jaffna Roast Chicken & Prawn Kottu', 'Kottu & Roti', 'Northern spice blend chicken & tiger prawn kottu finished with roasted fennel, curry leaves, and coconut cream.', 1620, 490, FALSE, TRUE, 19, 870, 'kottu'),
  ('food-din-1', 'rest-dinemore', 'Mughlai Roast Chicken & Egg Biriyani', 'Biriyani & Rice', 'Fragrant saffron basmati rice layered with spiced quarter chicken, boiled egg, mint sambol, raita, and Malay pickle.', 1450, 480, TRUE, FALSE, 15, 910, 'biriyani'),
  ('food-din-2', 'rest-dinemore', 'Dinemore Supreme Cheese Chicken Kottu', 'Kottu & Roti', 'Loaded with chargrilled chicken strips, melted mozzarella ribbons, garlic mayo drizzle, and mild aromatic gravy.', 1490, 440, TRUE, FALSE, 16, 940, 'cheese_kottu'),
  ('food-din-3', 'rest-dinemore', 'Crispy Spicy Chicken Kottu Classic', 'Kottu & Roti', 'Crowd-favourite spicy crispy chicken kottu served hot with roasted chilli gravy.', 1190, 380, FALSE, TRUE, 14, 820, 'kottu'),
  ('food-raj-1', 'rest-rajabojun', 'Ceylonese Claypot Chicken Kottu', 'Kottu & Roti', 'Traditional claypot-spiced chicken kottu with tempered mustard seeds, pandan leaf, and fried onions.', 1180, 360, TRUE, TRUE, 17, 790, 'kottu'),
  ('food-raj-2', 'rest-rajabojun', 'Sri Lankan Mixed Chopsuey Fried Rice', 'Biriyani & Rice', 'Keeri samba fried rice with devilled chicken, sausages, fried egg, vegetable chop suey, and chilli paste.', 1320, 400, TRUE, FALSE, 18, 860, 'fried_rice'),
  ('food-raj-3', 'rest-rajabojun', 'Royal Kithul Jaggery Cashew Wattalappan', 'Beverages & Desserts', 'Steamed coconut custard pudding sweetened with pure Kithul jaggery, cardamom, nutmeg, and roasted cashews.', 590, 250, TRUE, FALSE, 5, 410, 'wattalappan'),
  ('food-str-1', 'rest-streetburger', 'Colombo Kochchi Double Smash Burger', 'Burgers & Wraps', 'Two seared smash beef or chicken patties, double American cheese, caramelized onions, and fiery kochchi chilli aioli on brioche.', 1590, 450, TRUE, TRUE, 16, 920, 'burger'),
  ('food-str-2', 'rest-streetburger', 'Smoky BBQ Pulled Chicken Cheese Kottu', 'Kottu & Roti', 'Fusion grilled burger-style pulled chicken cheese kottu topped with crispy onion rings and jalapeños.', 1640, 480, TRUE, FALSE, 18, 990, 'cheese_kottu'),
  ('food-man-1', 'rest-mangotree', 'Kandy Thalappakatti Mutton & Chicken Biriyani', 'Biriyani & Rice', 'Slow-cooked seeraga samba rice with tender spiced meat, caramelized shallots, boiled egg, dalcha gravy, and onion raita.', 1690, 550, TRUE, TRUE, 20, 950, 'biriyani'),
  ('food-man-2', 'rest-mangotree', 'Tandoori Butter Chicken Kottu', 'Kottu & Roti', 'Charcoal-roasted tandoori chicken tikka tossed into hot roti strips with velvety makhani butter gravy.', 1380, 420, FALSE, FALSE, 18, 880, 'kottu'),
  ('food-per-1', 'rest-perera', 'P&S Classic Sri Lankan Chicken Kottu', 'Kottu & Roti', 'Homestyle mild-to-spicy chicken kottu beloved across the island, served with rich gravy and chilli paste.', 990, 320, TRUE, FALSE, 14, 740, 'kottu'),
  ('food-per-2', 'rest-perera', 'Southern Devilled Chicken Fried Rice', 'Biriyani & Rice', 'Fragrant vegetable and egg fried rice served with sweet-and-spicy devilled chicken and crispy papadam.', 1080, 350, TRUE, FALSE, 15, 790, 'fried_rice')
ON CONFLICT (id) DO NOTHING;

INSERT INTO food_addons (id, food_item_id, label, price_lkr) VALUES
  ('add-cheese', 'food-pil-1', 'Melted Cheddar & Mozzarella', 280),
  ('add-egg', 'food-pil-1', 'Bullseye Fried Egg', 140),
  ('add-chicken', 'food-pil-1', 'Extra Quarter Roast Chicken', 450),
  ('add-dbl-cheese', 'food-pil-2', 'Double Cheese Overload', 320),
  ('add-bacon', 'food-pil-2', 'Crispy Beef Bacon Strips', 380),
  ('add-scoop', 'food-pil-3', 'Vanilla Ice Cream Scoop', 180),
  ('add-egg-u', 'food-upa-1', '2 Fried Eggs', 240),
  ('add-lunumiris', 'food-upa-1', 'Extra Katta Sambol & Gravy', 120),
  ('add-frik', 'food-upa-2', '2 Extra Dutch Frikkadels', 260),
  ('add-cashew', 'food-upa-2', 'Creamy Cashew & Pea Curry', 340),
  ('add-milk-hopper', 'food-upa-3', 'Sweet Jaggery Milk Hopper', 220),
  ('add-prawns', 'food-min-1', 'Extra Hot Butter Cuttlefish Side', 580),
  ('add-chilli-paste', 'food-min-1', 'Jar of Homemade Prawn Chilli Paste', 290),
  ('add-cassava', 'food-min-2', 'Spiced Kochchi Cassava Chips', 240),
  ('add-crab-gravy', 'food-min-3', 'Lagoon Crab Curry Gravy Bowl', 420),
  ('add-wattalappan', 'food-din-1', 'Kithul Jaggery Wattalappan Slice', 320),
  ('add-tandoori-leg', 'food-din-1', 'Extra Tandoori Chicken Leg', 490),
  ('add-sub-sauce', 'food-din-2', 'Signature Garlic Submarine Dip', 160),
  ('add-egg-d', 'food-din-3', 'Fried Egg', 140),
  ('add-polsambol', 'food-raj-1', 'Fresh Pol Sambol & Dry Fish', 180),
  ('add-devilled-chk', 'food-raj-2', 'Extra Devilled Chicken Portion', 440),
  ('add-fries', 'food-str-1', 'Peri-Peri Loaded Cheese Fries', 420),
  ('add-patty', 'food-str-1', '3rd Smash Patty + Cheese', 490),
  ('add-jalapeno', 'food-str-2', 'Extra Pickled Jalapeños & Cheese', 240),
  ('add-kebab', 'food-man-1', '2 Seekh Chicken Kebabs', 420),
  ('add-naan-cheese', 'food-man-2', 'Grated Paneer & Mozzarella', 290),
  ('add-cutlet', 'food-per-1', '2 Crispy Fish Cutlets', 220),
  ('add-rolls', 'food-per-2', '2 Chinese Mutton Rolls', 260)
ON CONFLICT (id) DO NOTHING;

INSERT INTO charity_organizations (id, name, category, registration_no, summary, impact_metric, total_raised_on_platform_lkr, verified_badge) VALUES
  ('char-suwaseriya', '1990 Suwa Seriya Emergency Ambulance Foundation', 'Emergency Healthcare', 'SL-PARL-ACT-18-2018', 'Provides free pre-hospital emergency ambulance care across all 9 provinces of Sri Lanka with an average response time under 12 minutes.', 'LKR 1,000 funds medical oxygen & consumables for 2 emergency rescues', 1485000, TRUE),
  ('char-littlehearts', 'Little Hearts – Lady Ridgeway Children’s Hospital', 'Children & Education', 'SL-MOH-LH-2016', 'National cardiac and critical care complex project saving children born with congenital heart disease across Sri Lanka.', 'LKR 500 supports pediatric ICU diagnostic consumables for a child', 2190000, TRUE),
  ('char-sos', 'SOS Children’s Villages Sri Lanka (Piliyandala & Nuwara Eliya)', 'Children & Education', 'SL-VOL-SOC-1981-04', 'Provides loving family homes, school books, and nutrition for vulnerable children across 6 villages in Sri Lanka.', 'LKR 750 provides 3 nutritious hot meals and school stationery for a child', 940000, TRUE),
  ('char-redcross', 'Sri Lanka Red Cross Flood & Landslide Relief Fund', 'Disaster Relief', 'SL-RC-CHARTER-1936', 'Delivers emergency dry rations, clean drinking water, and medical relief to families affected by monsoon floods in Ratnapura, Galle, and Kalutara.', 'LKR 1,500 supplies a 3-day emergency dry ration pack for a rural family', 1120000, TRUE),
  ('char-sarvodaya', 'Sarvodaya Community Midday Meal Initiative', 'Community Nutrition', 'SL-ACT-16-1972', 'Supports rural pre-school nutrition kitchens providing warm rice, dhal, egg, and leafy greens to children in plantation and dry-zone districts.', 'LKR 500 sponsors 4 wholesome village preschool lunches', 785000, TRUE)
ON CONFLICT (id) DO NOTHING;

INSERT INTO promotional_offers (id, title, business_name, category, city, discount_label, promo_code, description, min_spend_lkr, max_discount_lkr, valid_until, is_sponsored, accent_color) VALUES
  ('off-first50', 'Get 50% Off Your First Order', 'GO DUDE Food Network', 'Restaurants', 'All Sri Lanka', '50% OFF', 'GODUDE50', 'Enjoy 50% off (up to LKR 600) on Chicken Kottu, Cheese Kottu, and Biriyani from top-rated partner restaurants.', 1000, 600, '2027-12-31', TRUE, '#16a34a'),
  ('off-cinnamon-hotel', '30% Off Weekend High Tea & Dinner Buffet', 'Galle Face Heritage Hotel', 'Hotels & Stays', 'Colombo', '30% OFF', 'HERITAGE30', 'Exclusive discount for GO DUDE members on oceanfront dinner buffets and weekend staycations in Colombo 01.', 2500, 1500, '2027-12-31', TRUE, '#2563eb'),
  ('off-tuktuk', 'LKR 150 Off Rainy Evening Tuk-Tuk & Car Rides', 'GO DUDE Pick & Drop', 'Ride Deals', 'All Sri Lanka', 'LKR 150 OFF', 'RIDE150', 'Save LKR 150 on any Point-to-Point or Flexible Ride across Colombo, Kandy, and Galle.', 400, 150, '2027-12-31', FALSE, '#1d4ed8'),
  ('off-kandy-resort', '25% Off Hill Country Boutique Stay & Spa', 'Earl’s Kandy Regency Resort', 'Hotels & Stays', 'Kandy', '25% OFF', 'KANDY25', 'Special rate for GO DUDE riders and customers visiting Kandy Esala & weekend getaways.', 3000, 2000, '2027-12-31', TRUE, '#7c3aed'),
  ('off-cargills', '20% Off Ceylon Tea & Spice Gift Hampers', 'Ceylon Artisan Tea Lounge', 'Local Businesses', 'Galle', '20% OFF', 'CEYLONTEA20', 'Hand-picked Nuwara Eliya Pekoe tea and cinnamon gift boxes delivered via GO DUDE Pick & Drop.', 1200, 500, '2027-12-31', TRUE, '#d97706'),
  ('off-pilawoos', 'Free Iced Milo + LKR 300 Off Kottu Feast', 'Hotel de Pilawoos', 'Restaurants', 'Colombo', 'LKR 300 OFF', 'KOTTUKING', 'Order any 2 Kottu portions and get LKR 300 instant discount plus double savings points.', 1800, 300, '2027-12-31', FALSE, '#15803d')
ON CONFLICT (id) DO NOTHING;

INSERT INTO business_membership_plans (id, name, monthly_price_lkr, ad_slots_per_month, reach_estimate, features, recommended) VALUES
  ('plan-starter', 'Local Merchant Starter', 4500, 2, '15,000+ Nearby Customers', '["2 Featured Offer Cards in City Feed", "Custom Promo Code Generator", "Verified Local Partner Badge", "Monthly Click & Redemption Report"]'::jsonb, FALSE),
  ('plan-growth', 'Restaurant & Hotel Growth', 12500, 6, '65,000+ High-Intent Users', '["Priority Home Screen Banner Placement", "6 Sponsored Offer Cards Across Sri Lanka", "Top Ranking Boost in Food Discovery", "Real-time Conversion & Order Analytics"]'::jsonb, TRUE),
  ('plan-enterprise', 'Islandwide Brand Enterprise', 29000, 20, '250,000+ Islandwide Users', '["Unlimited Promotional Campaigns", "Home Hero Carousel Sponsorship", "Dedicated Account Manager", "Co-Branded 10% Savings Boost Campaigns"]'::jsonb, FALSE)
ON CONFLICT (id) DO NOTHING;
