-----------------------------------
-- HELM skills: areas, the skill each one needs, and what unlocks there. Read by modules/custom/late/helm_skills.lua.
--
-- need    = the skill an area asks for. It teaches up to need + 30 (100 at most).
-- unlocks = { skill, weight, item }: added to the area's own drops from that skill on. An area's own drops (scripts/globals/
--           hobbies/helm/data.lua) stay as they are and weigh about 10000 together, so a weight of 300 is about 3%.
-- from    = where the need comes from: 'grid' is AscensionXI's own step for that area, 'pick' is a choice made for this file.
--
-- The 14 areas with drops and breakRate have no gathering points in the game. custom/late/helm_areas.lua puts them there, at
-- the places in helm_spots_data.lua. Their drops are era items that suit the crafts at that skill, not AscensionXI's lists.
--
-- Areas without an entry keep the era's rules: the [S] areas, Abyssea, and Pashhow Marshlands (quest peppers only).
-----------------------------------
return
{
    skills =
    {
        [xi.helmType.HARVESTING] = { name = 'Harvesting', var = 'HelmSkill[Harvesting]', clusters = { xi.item.ICE_CLUSTER,   xi.item.LIGHTNING_CLUSTER } },
        [xi.helmType.EXCAVATION] = { name = 'Excavation', var = 'HelmSkill[Excavation]', clusters = { xi.item.LIGHT_CLUSTER, xi.item.DARK_CLUSTER      } },
        [xi.helmType.LOGGING]    = { name = 'Logging',    var = 'HelmSkill[Logging]',    clusters = { xi.item.WATER_CLUSTER, xi.item.WIND_CLUSTER      } },
        [xi.helmType.MINING]     = { name = 'Mining',     var = 'HelmSkill[Mining]',     clusters = { xi.item.FIRE_CLUSTER,  xi.item.EARTH_CLUSTER     } },
    },

    -- The game holds back its best ores and logs where it drops them. Where one joins an area here, it brings its limit.
    perDay = -- finds a day in each area. Mount Zhayolm has the adaman and khroma limits, Halvung runs out of the other two.
    {
        [xi.item.CHUNK_OF_ADAMAN_ORE]     = 10,
        [xi.item.CHUNK_OF_KHROMA_ORE]     =  2,
        [xi.item.CHUNK_OF_LUMINIUM_ORE]   =  2,
        [xi.item.CHUNK_OF_ORICHALCUM_ORE] =  5,
    },

    perVisit = -- the unlocks that run out over a visit, as in Gusgen Mines and Lufaise Meadows: 20 together
    {
        max  = 20,
        pool =
        {
            xi.item.CHUNK_OF_DARKSTEEL_ORE,
            xi.item.CHUNK_OF_GOLD_ORE,
            xi.item.ELM_LOG,
            xi.item.OAK_LOG,
        },
    },

    zones =
    {
        [xi.helmType.MINING] =
        {
            [xi.zone.ZERUHN_MINES] =
            {
                name = 'Zeruhn Mines', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 800, xi.item.FLINT_STONE          },
                    { 20, 300, xi.item.RED_ROCK             }, -- the day's colored rock, as everywhere else
                    { 30, 150, xi.item.CHUNK_OF_MYTHRIL_ORE },
                },
            },

            [xi.zone.YUGHOTT_GROTTO] =
            {
                name = 'Yughott Grotto', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 600, xi.item.HANDFUL_OF_IRON_SAND  },
                    { 20, 150, xi.item.CHUNK_OF_MYTHRIL_ORE  },
                    { 30, 200, xi.item.CHUNK_OF_ALUMINUM_ORE },
                },
            },

            [xi.zone.PALBOROUGH_MINES] =
            {
                name = 'Palborough Mines', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 100, xi.item.PAINITE                }, -- HorizonXI: 20
                    { 40, 250, xi.item.CHUNK_OF_DARKSTEEL_ORE },
                    { 50, 150, xi.item.CHUNK_OF_GOLD_ORE      },
                },
            },

            [xi.zone.GUSGEN_MINES] =
            {
                name = 'Gusgen Mines', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 300, xi.item.CHUNK_OF_MYTHRIL_ORE  },
                    { 40, 300, xi.item.CHUNK_OF_ALUMINUM_ORE },
                    { 50, 150, xi.item.CHUNK_OF_PLATINUM_ORE },
                },
            },

            [xi.zone.OLDTON_MOVALPOLOS] =
            {
                name = 'Oldton Movalpolos', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 400, xi.item.RED_ROCK              },
                    { 40, 250, xi.item.CHUNK_OF_ALUMINUM_ORE },
                },
            },

            [xi.zone.NEWTON_MOVALPOLOS] =
            {
                name = 'Newton Movalpolos', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 300, xi.item.GOBLIN_DIE          },
                    { 50, 100, xi.item.CHUNK_OF_ADAMAN_ORE },
                },
            },

            [xi.zone.GUSTAV_TUNNEL] =
            {
                name = 'Gustav Tunnel', need = 40, from = 'grid', breakRate = 50,
                drops =
                {
                    { 2000, xi.item.CHUNK_OF_IRON_ORE      },
                    { 1300, xi.item.HANDFUL_OF_IRON_SAND   },
                    { 1200, xi.item.FLINT_STONE            },
                    { 1100, xi.item.CHUNK_OF_ZINC_ORE      },
                    { 1100, xi.item.CHUNK_OF_MYTHRIL_ORE   },
                    { 1000, xi.item.CHUNK_OF_SILVER_ORE    },
                    {  900, xi.item.IGNEOUS_ROCK           },
                    {  700, xi.item.PINCH_OF_BOMB_ASH      },
                    {  400, xi.item.CHUNK_OF_DARKSTEEL_ORE },
                    {  300, xi.item.RED_ROCK               },
                },

                unlocks =
                {
                    { 50, 250, xi.item.CHUNK_OF_ALUMINUM_ORE },
                    { 60, 300, xi.item.CHUNK_OF_GOLD_ORE     },
                    { 70, 120, xi.item.CHUNK_OF_PLATINUM_ORE },
                },
            },

            [xi.zone.SEA_SERPENT_GROTTO] =
            {
                name = 'Sea Serpent Grotto', need = 40, from = 'grid', breakRate = 50,
                drops =
                {
                    { 2000, xi.item.CHUNK_OF_SILVER_ORE  },
                    { 1700, xi.item.CHUNK_OF_MYTHRIL_ORE },
                    { 1200, xi.item.CHUNK_OF_ZINC_ORE    },
                    { 1100, xi.item.CHUNK_OF_COPPER_ORE  },
                    { 1000, xi.item.CHUNK_OF_TIN_ORE     },
                    { 1000, xi.item.CHUNK_OF_ROCK_SALT   },
                    {  800, xi.item.CHUNK_OF_GOLD_ORE    },
                    {  600, xi.item.SHELL_BUG            },
                    {  400, xi.item.CORAL_FRAGMENT       },
                    {  200, xi.item.RED_ROCK             },
                },

                unlocks =
                {
                    { 50, 300, xi.item.CHUNK_OF_ALUMINUM_ORE },
                    { 60, 200, xi.item.CHUNK_OF_PLATINUM_ORE },
                    { 70, 150, xi.item.AQUAMARINE            },
                },
            },

            [xi.zone.HALVUNG] =
            {
                name = 'Halvung', need = 40, from = 'pick',
                unlocks =
                {
                    { 50, 300, xi.item.CHUNK_OF_DARKSTEEL_ORE },
                    { 60, 100, xi.item.CHUNK_OF_ADAMAN_ORE    },
                    { 70,  10, xi.item.CHUNK_OF_KHROMA_ORE    },
                },
            },

            [xi.zone.KUFTAL_TUNNEL] =
            {
                name = 'Kuftal Tunnel', need = 60, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1700, xi.item.CHUNK_OF_IRON_ORE      },
                    { 1300, xi.item.FLINT_STONE            },
                    { 1200, xi.item.HANDFUL_OF_IRON_SAND   },
                    { 1100, xi.item.PINCH_OF_SULFUR        },
                    { 1100, xi.item.CHUNK_OF_MYTHRIL_ORE   },
                    { 1000, xi.item.PINCH_OF_BOMB_ASH      },
                    {  900, xi.item.IGNEOUS_ROCK           },
                    {  700, xi.item.CHUNK_OF_DARKSTEEL_ORE },
                    {  500, xi.item.CHUNK_OF_GOLD_ORE      },
                    {  400, xi.item.RED_ROCK               },
                    {  100, xi.item.CHUNK_OF_ADAMAN_ORE    },
                },

                unlocks =
                {
                    { 70, 300, xi.item.CHUNK_OF_ALUMINUM_ORE   },
                    { 80, 200, xi.item.CHUNK_OF_PLATINUM_ORE   },
                    { 90,  60, xi.item.CHUNK_OF_ORICHALCUM_ORE },
                },
            },

            [xi.zone.LABYRINTH_OF_ONZOZO] =
            {
                name = 'Labyrinth of Onzozo', need = 60, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1600, xi.item.CHUNK_OF_MYTHRIL_ORE  },
                    { 1500, xi.item.CHUNK_OF_SILVER_ORE   },
                    { 1300, xi.item.PEBBLE                },
                    { 1200, xi.item.CHUNK_OF_ZINC_ORE     },
                    { 1100, xi.item.CHUNK_OF_COPPER_ORE   },
                    { 1100, xi.item.CHUNK_OF_GOLD_ORE     },
                    {  900, xi.item.IGNEOUS_ROCK          },
                    {  600, xi.item.CHUNK_OF_ALUMINUM_ORE },
                    {  500, xi.item.RED_ROCK              },
                    {  200, xi.item.CHUNK_OF_PLATINUM_ORE },
                },

                unlocks =
                {
                    { 70, 250, xi.item.CHUNK_OF_DARKSTEEL_ORE  },
                    { 80, 120, xi.item.CHUNK_OF_ORICHALCUM_ORE },
                    { 90,  10, xi.item.CHUNK_OF_LUMINIUM_ORE   },
                },
            },

            [xi.zone.MOUNT_ZHAYOLM] =
            {
                name = 'Mount Zhayolm', need = 60, from = 'pick',
                unlocks =
                {
                    { 70, 400, xi.item.CHUNK_OF_AHT_URHGAN_BRASS },
                    { 80,  50, xi.item.CHUNK_OF_ORICHALCUM_ORE   },
                    { 90,  10, xi.item.CHUNK_OF_LUMINIUM_ORE     },
                },
            },

            [xi.zone.IFRITS_CAULDRON] =
            {
                name = 'Ifrit\'s Cauldron', need = 80, from = 'grid',
                unlocks =
                {
                    { 85, 300, xi.item.CHUNK_OF_PLATINUM_ORE },
                    { 95,  10, xi.item.CHUNK_OF_KHROMA_ORE   },
                },
            },
        },

        [xi.helmType.HARVESTING] =
        {
            [xi.zone.WEST_SARUTABARUTA] =
            {
                name = 'West Sarutabaruta', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 600, xi.item.WILD_ONION      },
                    { 20, 400, xi.item.POT_OF_HONEY    },
                    { 30, 200, xi.item.LUMP_OF_BEESWAX },
                },
            },

            [xi.zone.GIDDEUS] =
            {
                name = 'Giddeus', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 600, xi.item.BEEHIVE_CHIP    },
                    { 20, 400, xi.item.SLEEPSHROOM     },
                    { 30, 200, xi.item.SPIDER_WEB      }, -- HorizonXI: 30
                    { 40,  50, xi.item.PHOENIX_FEATHER }, -- HorizonXI: 40
                },
            },

            [xi.zone.MERIPHATAUD_MOUNTAINS] =
            {
                name = 'Meriphataud Mountains', need = 20, from = 'grid', breakRate = 10,
                drops =
                {
                    { 1500, xi.item.BALL_OF_SARUTA_COTTON   },
                    { 1400, xi.item.FLAX_FLOWER             },
                    { 1200, xi.item.CLUMP_OF_MOKO_GRASS     },
                    { 1100, xi.item.CLUMP_OF_RED_MOKO_GRASS },
                    { 1000, xi.item.EAR_OF_MILLIONCORN      },
                    {  800, xi.item.SPRIG_OF_FRESH_MARJORAM },
                    {  800, xi.item.BIRD_FEATHER            },
                    {  700, xi.item.WILD_ONION              },
                    {  500, xi.item.SPRIG_OF_FRESH_MUGWORT  },
                    {  400, xi.item.BAG_OF_GRAIN_SEEDS      },
                    {  300, xi.item.WIJNRUIT                },
                    {  300, xi.item.BEEHIVE_CHIP            },
                },

                unlocks =
                {
                    { 30, 400, xi.item.SPRIG_OF_SAGE      },
                    { 40, 300, xi.item.GIANT_BIRD_FEATHER },
                    { 50, 200, xi.item.SPIDER_WEB         },
                },
            },

            [xi.zone.BHAFLAU_THICKETS] =
            {
                name = 'Bhaflau Thickets', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 400, xi.item.SPRIG_OF_HOLY_BASIL },
                    { 40, 250, xi.item.SPIDER_WEB          },
                    { 50, 100, xi.item.WAMOURA_COCOON      },
                },
            },

            [xi.zone.WAJAOM_WOODLANDS] =
            {
                name = 'Wajaom Woodlands', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 400, xi.item.PUFFBALL           },
                    { 40, 250, xi.item.SPRIG_OF_MISTLETOE },
                    { 50, 100, xi.item.WAMOURA_COCOON     },
                },
            },

            [xi.zone.THE_SANCTUARY_OF_ZITAH] =
            {
                name = 'The Sanctuary of Zi\'Tah', need = 40, from = 'grid', breakRate = 12,
                drops =
                {
                    { 1500, xi.item.DANCESHROOM             },
                    { 1300, xi.item.WOOZYSHROOM             },
                    { 1200, xi.item.TREANT_BULB             },
                    { 1100, xi.item.HANDFUL_OF_BAY_LEAVES   },
                    { 1000, xi.item.CHAMOMILE               },
                    {  900, xi.item.SPRIG_OF_SAGE           },
                    {  900, xi.item.CLUMP_OF_RED_MOKO_GRASS },
                    {  700, xi.item.SPRIG_OF_HOLY_BASIL     },
                    {  500, xi.item.SPRIG_OF_FRESH_MUGWORT  },
                    {  500, xi.item.BEEHIVE_CHIP            },
                    {  400, xi.item.SCREAM_FUNGUS           },
                },

                unlocks =
                {
                    { 50, 300, xi.item.PUFFBALL           },
                    { 60, 250, xi.item.SPRIG_OF_MISTLETOE },
                    { 70, 200, xi.item.REISHI_MUSHROOM    },
                },
            },

            [xi.zone.YUHTUNGA_JUNGLE] =
            {
                name = 'Yuhtunga Jungle', need = 40, from = 'grid',
                unlocks =
                {
                    { 50, 300, xi.item.JAR_OF_TOAD_OIL }, -- HorizonXI: 30
                    { 60, 250, xi.item.CORAL_FUNGUS    },
                    { 70, 200, xi.item.REISHI_MUSHROOM },
                },
            },

            [xi.zone.CRAWLERS_NEST] =
            {
                name = 'Crawlers\' Nest', need = 60, from = 'grid', breakRate = 12,
                drops =
                {
                    { 1800, xi.item.PIECE_OF_CRAWLER_COCOON },
                    { 1400, xi.item.BEEHIVE_CHIP            },
                    { 1200, xi.item.DANCESHROOM             },
                    { 1100, xi.item.WOOZYSHROOM             },
                    { 1000, xi.item.POT_OF_HONEY            },
                    { 1000, xi.item.SCREAM_FUNGUS           },
                    {  900, xi.item.INSECT_WING             },
                    {  700, xi.item.LUMP_OF_BEESWAX         },
                    {  500, xi.item.CORAL_FUNGUS            },
                    {  400, xi.item.SPIDER_WEB              },
                },

                unlocks =
                {
                    { 70, 250, xi.item.REISHI_MUSHROOM },
                    { 80, 150, xi.item.KING_TRUFFLE    },
                    { 90,  80, xi.item.TWINCOON        },
                },
            },

            [xi.zone.YHOATOR_JUNGLE] =
            {
                name = 'Yhoator Jungle', need = 60, from = 'grid',
                unlocks =
                {
                    { 70, 300, xi.item.SPRIG_OF_MISTLETOE     }, -- HorizonXI: 30
                    { 80, 100, xi.item.SPOOL_OF_MALBORO_FIBER }, -- HorizonXI: 40
                    { 90, 200, xi.item.KING_TRUFFLE           },
                },
            },

            [xi.zone.THE_BOYAHDA_TREE] =
            {
                name = 'The Boyahda Tree', need = 80, from = 'grid', breakRate = 12,
                drops =
                {
                    { 1400, xi.item.CLUMP_OF_BOYAHDA_MOSS   },
                    { 1300, xi.item.DANCESHROOM             },
                    { 1200, xi.item.TREANT_BULB             },
                    { 1200, xi.item.CLUMP_OF_RED_MOKO_GRASS },
                    { 1100, xi.item.MALBORO_VINE            },
                    { 1000, xi.item.SCREAM_FUNGUS           },
                    {  900, xi.item.SPIDER_WEB              },
                    {  800, xi.item.CORAL_FUNGUS            },
                    {  700, xi.item.PIECE_OF_CRAWLER_COCOON },
                    {  400, xi.item.SPRIG_OF_MISTLETOE      },
                },

                unlocks =
                {
                    { 85, 200, xi.item.KING_TRUFFLE           },
                    { 90, 120, xi.item.SPOOL_OF_MALBORO_FIBER },
                    { 95, 100, xi.item.TWINCOON               },
                },
            },
        },

        [xi.helmType.LOGGING] =
        {
            [xi.zone.EAST_RONFAURE] =
            {
                name = 'East Ronfaure', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 500, xi.item.ELM_LOG    }, -- HorizonXI: 10
                    { 20, 400, xi.item.WALNUT_LOG },
                    { 30, 150, xi.item.OAK_LOG    },
                },
            },

            [xi.zone.GHELSBA_OUTPOST] =
            {
                name = 'Ghelsba Outpost', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 400, xi.item.CHESTNUT_LOG },
                    { 20, 400, xi.item.YEW_LOG      },
                    { 30, 150, xi.item.OAK_LOG      },
                },
            },

            [xi.zone.CARPENTERS_LANDING] =
            {
                name = 'Carpenters\' Landing', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 400, xi.item.CHESTNUT_LOG         },
                    { 40, 200, xi.item.BAG_OF_TREE_CUTTINGS },
                    { 50, 100, xi.item.PETRIFIED_LOG        }, -- HorizonXI: 20
                },
            },

            [xi.zone.JUGNER_FOREST] =
            {
                name = 'Jugner Forest', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 400, xi.item.ELM_LOG      },
                    { 40, 150, xi.item.KING_TRUFFLE }, -- HorizonXI: 30
                    { 50, 100, xi.item.EBONY_LOG    },
                },
            },

            [xi.zone.BUBURIMU_PENINSULA] =
            {
                name = 'Buburimu Peninsula', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 300, xi.item.REVIVAL_TREE_ROOT    },
                    { 40, 200, xi.item.BAG_OF_TREE_CUTTINGS },
                    { 50, 100, xi.item.PETRIFIED_LOG        },
                },
            },

            [xi.zone.LUFAISE_MEADOWS] =
            {
                name = 'Lufaise Meadows', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 400, xi.item.CHESTNUT_LOG  },
                    { 50, 100, xi.item.PETRIFIED_LOG },
                },
            },

            [xi.zone.MISAREAUX_COAST] =
            {
                name = 'Misareaux Coast', need = 20, from = 'pick',
                unlocks =
                {
                    { 30, 200, xi.item.BAG_OF_TREE_CUTTINGS },
                    { 50, 100, xi.item.PETRIFIED_LOG        },
                },
            },

            [xi.zone.DAVOI] =
            {
                name = 'Davoi', need = 40, from = 'grid', breakRate = 15,
                drops =
                {
                    { 1700, xi.item.WALNUT_LOG    },
                    { 1600, xi.item.CHESTNUT_LOG  },
                    { 1400, xi.item.YEW_LOG       },
                    { 1200, xi.item.ASH_LOG       },
                    { 1100, xi.item.HOLLY_LOG     },
                    {  900, xi.item.ARROWWOOD_LOG },
                    {  800, xi.item.ACORN         },
                    {  600, xi.item.DRYAD_ROOT    },
                    {  400, xi.item.ELM_LOG       },
                    {  300, xi.item.OAK_LOG       },
                },

                unlocks =
                {
                    { 50, 250, xi.item.ROSEWOOD_LOG },
                    { 60, 200, xi.item.EBONY_LOG    },
                    { 70, 120, xi.item.MAHOGANY_LOG },
                },
            },

            [xi.zone.YUHTUNGA_JUNGLE] =
            {
                name = 'Yuhtunga Jungle', need = 40, from = 'grid',
                unlocks =
                {
                    { 50, 300, xi.item.PERSIKOS         },
                    { 60, 150, xi.item.MAHOGANY_LOG     },
                    { 70, 100, xi.item.LACQUER_TREE_LOG }, -- HorizonXI: 40
                },
            },

            [xi.zone.CRAWLERS_NEST] =
            {
                name = 'Crawlers\' Nest', need = 60, from = 'grid', breakRate = 16,
                drops =
                {
                    { 1600, xi.item.DRYAD_ROOT    },
                    { 1500, xi.item.CHESTNUT_LOG  },
                    { 1400, xi.item.WALNUT_LOG    },
                    { 1300, xi.item.ARROWWOOD_LOG },
                    { 1100, xi.item.BEEHIVE_CHIP  },
                    {  900, xi.item.YEW_LOG       },
                    {  800, xi.item.OAK_LOG       },
                    {  600, xi.item.ROSEWOOD_LOG  },
                    {  500, xi.item.ELM_LOG       },
                    {  300, xi.item.PETRIFIED_LOG },
                },

                unlocks =
                {
                    { 70, 250, xi.item.EBONY_LOG        },
                    { 80, 150, xi.item.MAHOGANY_LOG     },
                    { 90, 120, xi.item.LACQUER_TREE_LOG },
                },
            },

            [xi.zone.YHOATOR_JUNGLE] =
            {
                name = 'Yhoator Jungle', need = 60, from = 'grid',
                unlocks =
                {
                    { 70, 250, xi.item.ROSEWOOD_LOG     },
                    { 80, 200, xi.item.PETRIFIED_LOG    },
                    { 90, 150, xi.item.LACQUER_TREE_LOG },
                },
            },

            [xi.zone.MAMOOK] =
            {
                name = 'Mamook', need = 60, from = 'pick',
                unlocks =
                {
                    { 70, 200, xi.item.MAHOGANY_LOG     },
                    { 80, 150, xi.item.LACQUER_TREE_LOG },
                },
            },

            [xi.zone.CAEDARVA_MIRE] =
            {
                name = 'Caedarva Mire', need = 60, from = 'pick',
                unlocks =
                {
                    { 70, 200, xi.item.MAHOGANY_LOG  },
                    { 80, 200, xi.item.PETRIFIED_LOG },
                },
            },

            [xi.zone.THE_BOYAHDA_TREE] =
            {
                name = 'The Boyahda Tree', need = 80, from = 'grid', breakRate = 18,
                drops =
                {
                    { 1900, xi.item.DRYAD_ROOT        },
                    { 1700, xi.item.REVIVAL_TREE_ROOT },
                    { 1200, xi.item.CHESTNUT_LOG      },
                    { 1100, xi.item.HOLLY_LOG         },
                    { 1000, xi.item.ROSEWOOD_LOG      },
                    {  900, xi.item.OAK_LOG           },
                    {  800, xi.item.EBONY_LOG         },
                    {  600, xi.item.ELM_LOG           },
                    {  400, xi.item.MAHOGANY_LOG      },
                    {  400, xi.item.PETRIFIED_LOG     },
                },

                unlocks =
                {
                    { 85, 200, xi.item.LACQUER_TREE_LOG },
                    { 95,  60, xi.item.BLOODWOOD_LOG    },
                },
            },
        },

        [xi.helmType.EXCAVATION] =
        {
            [xi.zone.DANGRUF_WADI] =
            {
                name = 'Dangruf Wadi', need = 0, from = 'grid', breakRate = 40,
                drops =
                {
                    { 2200, xi.item.BONE_CHIP       },
                    { 1700, xi.item.FLINT_STONE     },
                    { 1500, xi.item.LITTLE_WORM     },
                    { 1100, xi.item.GIANT_FEMUR     },
                    { 1000, xi.item.CRAB_SHELL      },
                    {  900, xi.item.SEASHELL        },
                    {  700, xi.item.PINCH_OF_SULFUR },
                    {  400, xi.item.BEETLE_SHELL    },
                    {  300, xi.item.LAPIS_LAZULI    },
                    {  200, xi.item.AMETHYST        },
                },

                unlocks =
                {
                    { 10, 400, xi.item.BEETLE_JAW },
                    { 20, 300, xi.item.RED_ROCK   },
                    { 30, 100, xi.item.TURQUOISE  },
                },
            },

            [xi.zone.TAHRONGI_CANYON] =
            {
                name = 'Tahrongi Canyon', need = 0, from = 'grid',
                unlocks =
                {
                    { 10, 300, xi.item.RED_ROCK   }, -- HorizonXI: 10
                    { 20, 400, xi.item.BEETLE_JAW },
                    { 40,  25, xi.item.RUBY       }, -- HorizonXI: 40
                },
            },

            [xi.zone.KORROLOKA_TUNNEL] =
            {
                name = 'Korroloka Tunnel', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 300, xi.item.RED_ROCK    }, -- HorizonXI: 10
                    { 40, 200, xi.item.PEARL       }, -- HorizonXI: 40
                    { 50, 100, xi.item.BLACK_PEARL }, -- HorizonXI: 50
                    { 60,  50, xi.item.SAPPHIRE    }, -- HorizonXI: 60
                },
            },

            [xi.zone.MAZE_OF_SHAKHRAMI] =
            {
                name = 'Maze of Shakhrami', need = 20, from = 'grid',
                unlocks =
                {
                    { 30, 500, xi.item.BEETLE_JAW },
                    { 40,  50, xi.item.TOPAZ      }, -- HorizonXI: 40
                    { 50,  50, xi.item.SPINEL     }, -- HorizonXI: 40
                },
            },

            [xi.zone.EASTERN_ALTEPA_DESERT] =
            {
                name = 'Eastern Altepa Desert', need = 40, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1700, xi.item.BONE_CHIP           },
                    { 1500, xi.item.SCORPION_CLAW       },
                    { 1400, xi.item.GIANT_FEMUR         },
                    { 1300, xi.item.SCORPION_SHELL      },
                    { 1200, xi.item.BAG_OF_CACTUS_STEMS },
                    { 1000, xi.item.SACK_OF_SILICA      },
                    {  800, xi.item.BEETLE_SHELL        },
                    {  600, xi.item.BEETLE_JAW          },
                    {  300, xi.item.RED_ROCK            },
                    {  200, xi.item.ANTLION_JAW         },
                },

                unlocks =
                {
                    { 50, 200, xi.item.HIGH_QUALITY_SCORPION_SHELL },
                    { 60, 150, xi.item.TURQUOISE                   },
                    { 70, 120, xi.item.SUNSTONE                    },
                },
            },

            [xi.zone.ATTOHWA_CHASM] =
            {
                name = 'Attohwa Chasm', need = 40, from = 'grid',
                unlocks =
                {
                    { 50,  50, xi.item.EMERALD                  }, -- HorizonXI: 40
                    { 60, 200, xi.item.DOLL_SHARD               },
                    { 70,  50, xi.item.HANDFUL_OF_WYVERN_SCALES },
                },
            },

            [xi.zone.WESTERN_ALTEPA_DESERT] =
            {
                name = 'Western Altepa Desert', need = 60, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1500, xi.item.BONE_CHIP           },
                    { 1400, xi.item.GIANT_FEMUR         },
                    { 1300, xi.item.SCORPION_SHELL      },
                    { 1300, xi.item.SCORPION_CLAW       },
                    { 1100, xi.item.BAG_OF_CACTUS_STEMS },
                    { 1000, xi.item.SACK_OF_SILICA      },
                    {  900, xi.item.MANTICORE_FANG      },
                    {  700, xi.item.BEETLE_JAW          },
                    {  400, xi.item.RED_ROCK            },
                    {  400, xi.item.ANTLION_JAW         },
                },

                unlocks =
                {
                    { 70, 300, xi.item.HIGH_QUALITY_SCORPION_SHELL },
                    { 80, 300, xi.item.RAM_HORN                    },
                    { 90,  40, xi.item.DRAGON_BONE                 },
                },
            },

            [xi.zone.QUICKSAND_CAVES] =
            {
                name = 'Quicksand Caves', need = 60, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1700, xi.item.BONE_CHIP      },
                    { 1400, xi.item.GIANT_FEMUR    },
                    { 1400, xi.item.ONYX           },
                    { 1300, xi.item.BEETLE_SHELL   },
                    { 1200, xi.item.BEETLE_JAW     },
                    { 1100, xi.item.SACK_OF_SILICA },
                    {  900, xi.item.RED_ROCK       },
                    {  400, xi.item.ANTLION_JAW    },
                    {  300, xi.item.SUNSTONE       },
                    {  300, xi.item.MOONSTONE      },
                },

                unlocks =
                {
                    { 70, 150, xi.item.PAINITE },
                    { 80, 120, xi.item.DIAMOND },
                    { 90,  40, xi.item.TOPAZ   },
                },
            },

            [xi.zone.CAPE_TERIGGAN] =
            {
                name = 'Cape Teriggan', need = 80, from = 'grid', breakRate = 50,
                drops =
                {
                    { 1400, xi.item.BONE_CHIP               },
                    { 1300, xi.item.GIANT_FEMUR             },
                    { 1200, xi.item.CRAB_SHELL              },
                    { 1100, xi.item.SHALL_SHELL             },
                    { 1000, xi.item.TURTLE_SHELL            },
                    { 1000, xi.item.SEASHELL                },
                    {  900, xi.item.CORAL_FRAGMENT          },
                    {  700, xi.item.PEARL                   },
                    {  700, xi.item.SHELL_BUG               },
                    {  400, xi.item.BLACK_PEARL             },
                    {  300, xi.item.HIGH_QUALITY_CRAB_SHELL },
                },

                unlocks =
                {
                    { 85, 200, xi.item.HANDFUL_OF_WYVERN_SCALES },
                    { 90,  60, xi.item.SAPPHIRE                 },
                    { 95,  80, xi.item.DRAGON_BONE              },
                },
            },
        },
    },
}
