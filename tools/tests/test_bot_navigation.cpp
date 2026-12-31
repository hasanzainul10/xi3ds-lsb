#include "../../modules/custom/cpp/bot_navigation.h"
#include <cassert>
#include <iostream>
#include <limits>
#include <vector>
struct Point { float x=0, y=0, z=0; };
int main()
{
    const Point target{};
    std::vector<Point> reservations{{1.8f,0,0}}; // a real player is already here
    for (int i=0; i<6; ++i)
    {
        auto next=botnav::chooseCombatPosition(target,1.8f,0.0f,2.8f,[&](Point& p)
        { return botnav::separated(p,reservations); });
        assert(next); assert(botnav::separated(*next,reservations));
        reservations.push_back(*next);
    }
    std::cout << "PASS six bots and a player get separate destinations even with the same preferred angle\n";
    for (const auto& a:reservations)
        for (const auto& b:reservations)
            if (&a!=&b) assert(botnav::horizontalDistanceSquared(a,b)>=1.25f*1.25f);
    int attempts=0;
    auto blocked=botnav::chooseCombatPosition(target,1.8f,0.0f,2.8f,[&](Point&){++attempts; return false;});
    assert(!blocked && attempts==32);
    std::cout << "PASS full/blocked area returns no slot with bounded search\n";
    std::vector<Point> corridor;
    for(int i=0;i<30;++i)
    {
        auto next=botnav::chooseCombatPosition(target,1.8f,0.0f,2.8f,[&](Point& p)
        { return std::abs(p.z)<0.4f && botnav::separated(p,corridor); });
        if(next) corridor.push_back(*next);
    }
    assert(!corridor.empty() && corridor.size()<8);
    for(auto p:corridor) assert(std::abs(p.z)<0.4f);
    std::cout << "PASS narrow corridor uses only available positions and leaves excess bots waiting\n";
    // (2026-12-19) the room is a wish: the same corridor takes everybody, with less and less room, never off the ground
    std::vector<Point> packed; int tight=0, overlap=0;
    for(int i=0;i<12;++i)
    {
        auto next=botnav::chooseSpacedPosition(target,1.8f,0.0f,2.8f,[&](Point& p,float gap,bool& crowded)
        {
            if(std::abs(p.z)>=0.4f) return false;
            if(!botnav::separated(p,packed,gap)) { crowded=true; return false; }
            return true;
        });
        assert(next && std::abs(next->z)<0.4f);
        if(!botnav::separated(*next,packed,0.5f)) ++overlap; else if(!botnav::separated(*next,packed)) ++tight;
        if(i<int(corridor.size())) assert(botnav::separated(*next,packed)); // (room enough: the usual distance)
        packed.push_back(*next);
    }
    assert(tight+overlap==12-int(corridor.size()));
    int asked=0;
    assert(!botnav::chooseSpacedPosition(target,1.8f,0.0f,2.8f,[&](Point&,float,bool&){++asked;return false;}) && asked==32);
    std::cout << "PASS less room is taken when there is no more; no ground or no way is not asked again\n";
    Point result{99,99,99}, from{}, wanted{0.4f,0,0};
    assert(!botnav::groundStep(from,wanted,result,[](auto&,auto&,auto&){return false;}));
    assert(result.x==99);
    assert(!botnav::groundStep(from,wanted,result,[](auto&,auto&,auto& out){out={0.1f,0,0};return true;}));
    assert(!botnav::groundStep(from,wanted,result,[](auto&,auto&,auto& out){out={0.4f,5,0};return true;}));
    assert(!botnav::groundStep(from,wanted,result,[](auto&,auto&,auto& out){out={0.4f,std::numeric_limits<float>::quiet_NaN(),0};return true;}));
    assert(botnav::groundStep(from,wanted,result,[](auto&,auto&,auto& out){out={0.4f,0.2f,0};return true;}));
    assert(result.x==0.4f && result.y==0.2f);
    std::cout << "PASS absent mesh, wall clipping, different floor and NaN rejected; sloped ground followed\n";
    const auto held=reservations[1];
    reservations.erase(reservations.begin()+1);
    assert(botnav::separated(held,reservations));
    Point sameFloor{held.x,10,held.z};
    assert(botnav::separated(sameFloor,reservations));
    std::cout << "PASS released reservation can be reused; other floors do not consume a slot\n";
    botnav::FollowTrail<Point> breadcrumbTrail;
    breadcrumbTrail.reset({0,0,0},0);
    auto left = botnav::followPosition(breadcrumbTrail,0,false,3);
    auto right = botnav::followPosition(breadcrumbTrail,1,false,3);
    assert(std::abs(left.x+3)<0.001f && std::abs(left.z+0.95f)<0.001f);
    assert(std::abs(right.z-0.95f)<0.001f);
    breadcrumbTrail.update({4,0,0});breadcrumbTrail.update({4,0,4});
    auto behindCorner=breadcrumbTrail.behind(3,0);
    assert(std::abs(behindCorner.x-4)<0.001f && std::abs(behindCorner.z-1)<0.001f);
    std::cout << "PASS staggered follow destinations and corner breadcrumbs\n";
}
